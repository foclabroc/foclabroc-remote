import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../models/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/ui_kit.dart';
import '../utils/cheevos.dart';
import '../utils/media_check.dart';
import '../widgets/running_extras.dart';
import 'game_detail_screen.dart';
import '../services/media_server.dart';
import '../services/ui_prefs.dart';

class RunningGameScreen extends StatefulWidget {
  /// Onglet visible ? Sans ça, les mesures tournaient en continu (jusqu'à une
  /// dizaine de commandes SSH par seconde) même sur un autre onglet.
  final ValueListenable<bool>? visible;
  const RunningGameScreen({super.key, this.visible});

  @override
  State<RunningGameScreen> createState() => _RunningGameScreenState();
}

class _RunningGameScreenState extends State<RunningGameScreen> {
  Map<String, String> _gameInfo = {};
  Map<String, dynamic> _gameJson = {};
  Uint8List? _ambientSrc;
  Color? _ambient; // réponse complète d'ES (pour la fiche)
  bool _loading = false;
  String _playTime = '';
  Uint8List? _imageBytes;
  Uint8List? _wheelBytes;
  bool _imageTried = false;
  bool _wheelTried = false;
  Timer? _autoRefresh;
  Timer? _timeRefresh;
  Timer? _statsRefresh;

  // Stats système
  double _cpuTemp = 0;
  double _cpuUsage = 0;
  int _ramUsed = 0;
  int _ramTotal = 0;
  List<int> _prevCpu = [];

  // Capture vidéo 30s
  bool _capturing = false;
  int _captureRemaining = 0;
  Timer? _captureTimer;
  bool _captureCancelled = false;

  // Pending scrap tracking (to finalize when the game ends)
  bool _hasPendingScrap = false;
  String? _previousRomPath; // pour détecter la transition running → idle
  Timer? _finalizeTimer;    // débounce de la finalisation pour éviter race avec relaunch
  bool _finalizing = false; // évite réentrance

  @override
  void initState() {
    super.initState();
    UiPrefs.glow.addListener(_onPrefs);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = context.read<AppState>();
      if (state.isConnected) {
        _fetchGameInfo();
        // Si l'app a été tuée pendant qu'un scrap était pending et qu'aucun jeu
        // ne tourne actuellement → finalise.
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted && _gameInfo.isEmpty) _autoFinalizePending();
        });
      }
    });
    _autoRefresh = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted && context.read<AppState>().isConnected) _fetchGameInfo();
    });
    _timeRefresh = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _shown && context.read<AppState>().isConnected && _gameInfo.isNotEmpty) {
        _fetchPlayTime();
      }
    });
    // Stats CPU/RAM toutes les 3s
    _statsRefresh = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted && _shown && context.read<AppState>().isConnected) _fetchStats();
    });
  }

  /// Écran réellement à l'écran (onglet actif et appli au premier plan)
  bool get _shown =>
      (widget.visible?.value ?? true) &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<void> _fetchStats() async {
    await Future.wait([_fetchCpuTemp(), _fetchCpuUsage(), _fetchRam()]);
    if (mounted) setState(() {});
  }

  Future<void> _fetchCpuTemp() async {
    final raw = await _execDirect(
      'cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo 0');
    final numLine = raw.split('\n').lastWhere(
        (l) => RegExp(r'^\d+$').hasMatch(l.trim()), orElse: () => '0');
    final val = int.tryParse(numLine.trim()) ?? 0;
    _cpuTemp = val > 1000 ? val / 1000.0 : val.toDouble();
  }

  Future<void> _fetchCpuUsage() async {
    final raw = await _execDirect('cat /proc/stat');
    final cpuLine = raw.split('\n').firstWhere(
        (l) => l.startsWith('cpu '), orElse: () => '');
    if (cpuLine.isEmpty) return;
    final parts = cpuLine.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
    if (parts.length < 5) return;
    try {
      final values = parts.skip(1).map(int.parse).toList();
      final idle = values[3] + (values.length > 4 ? values[4] : 0);
      final total = values.reduce((a, b) => a + b);
      if (_prevCpu.length == 2) {
        final diffTotal = total - _prevCpu[0];
        final diffIdle  = idle  - _prevCpu[1];
        if (diffTotal > 0) _cpuUsage = ((diffTotal - diffIdle) / diffTotal * 100).clamp(0.0, 100.0);
      }
      _prevCpu = [total, idle];
    } catch (_) {}
  }

  Future<void> _fetchRam() async {
    final raw = await _execDirect('cat /proc/meminfo');
    int total = 0, available = 0;
    for (final line in raw.split('\n')) {
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final val = int.tryParse(parts[1]) ?? 0;
      if (line.startsWith('MemTotal')) total = val;
      if (line.startsWith('MemAvailable')) available = val;
    }
    _ramTotal = total ~/ 1024;
    _ramUsed  = (total - available) ~/ 1024;
  }

  void _onPrefs() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    UiPrefs.glow.removeListener(_onPrefs);
    _autoRefresh?.cancel();
    _timeRefresh?.cancel();
    _statsRefresh?.cancel();
    _captureTimer?.cancel();
    _finalizeTimer?.cancel();
    super.dispose();
  }

  Future<String> _execDirect(String cmd) async {
    try {
      final state = context.read<AppState>();
      final session = await state.ssh.client!.execute(cmd);
      final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await session.done;
      return utf8.decode(bytes, allowMalformed: true).trim();
    } catch (_) {
      return '';
    }
  }

  Future<void> _fetchPlayTime() async {
    try {
      // emulatorlauncher (la plupart des émulateurs), sinon les émulateurs qui
      // se lancent directement (Switch, PS3...). Une seule commande SSH au lieu
      // de jusqu'à 10 à la suite chaque seconde.
      final t = await _execDirect(
        'for p in emulatorlauncher ryujinx yuzu suyu torzu rpcs3 xemu cemu ppsspp dolphin-emu; do '
        "t=\$(ps -o etime= -C \$p 2>/dev/null | head -1 | tr -d '[:blank:]'); "
        '[ -n "\$t" ] && { echo "\$t"; break; }; done',
      );
      if (mounted && t.isNotEmpty) setState(() => _playTime = t);
    } catch (_) {}
  }

  /// Ouvre la fiche complète du jeu en cours (comme depuis la Bibliothèque).
  void _openGamePage() {
    final game = Map<String, dynamic>.from(_gameJson);
    final sys = (game['systemName'] ?? '').toString();
    if (sys.isNotEmpty) game['_systemName'] ??= sys;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => GameDetailScreen(
        game: game,
        fetchImage: _fetchImageDirect,
        getSystemLogo: sys.isEmpty ? null : (_) => _fetchImageDirect('/systems/$sys/logo'),
      ),
    ));
  }

  Future<Uint8List?> _fetchImageDirect(String path) async {
    try {
      if (path.isEmpty || path == 'null') return null;
      // Serveur HTTP temporaire (rapide), sinon curl + SFTP
      if (!path.startsWith('http') && MediaServer.instance.ready) {
        final b = await MediaServer.instance.getBytes(MediaServer.instance.urlFor(path));
        if (b != null && b.length > 100) return b;
      }
      if (!mounted) return null;
      final state = context.read<AppState>();
      final url = path.startsWith('http') ? path : 'http://127.0.0.1:1234$path';
      final tmp = '/tmp/img_${DateTime.now().millisecondsSinceEpoch}';
      // -f : une erreur HTTP (404 « media not found ») ne crée pas de fichier,
      // au lieu d'enregistrer le texte d'erreur comme une image
      await _execDirect('rm -f "$tmp"; curl -sf "$url" -o "$tmp"');
      await Future.delayed(const Duration(milliseconds: 100));
      Uint8List bytes;
      try {
        bytes = await state.ssh.downloadFile(tmp);
      } finally {
        await _execDirect('rm -f "$tmp"');
      }
      // fichier absent (200 vide) ou trop petit pour être une image
      return bytes.length > 64 ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _fetchGameInfo() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final raw = await _execDirect('curl -s http://127.0.0.1:1234/runningGame 2>/dev/null');

      if (raw.isEmpty) {
        setState(() { _gameInfo = {}; _imageBytes = null; _wheelBytes = null; _playTime = ''; _loading = false; });
        if (mounted) context.read<AppState>().setGameRunning(false);
        return;
      }

      final info = <String, String>{};
      try {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        _gameJson = json;
        for (final f in ['name', 'systemName', 'emulator', 'core', 'image', 'thumbnail', 'wheel', 'marquee', 'manual', 'cheevosId', 'developer', 'players', 'rating', 'genre', 'path']) {
          final v = json[f];
          if (v != null && v.toString().isNotEmpty && v.toString() != 'null') {
            info[f] = v.toString();
          }
        }
      } catch (_) {}

      if (info['name'] == null) {
        // Transition jeu en cours → aucun jeu : programme la finalisation
        // dans 1s. Court débounce car le flag isLaunchingGame d'AppState
        // protège déjà des relaunches via l'app.
        if (_previousRomPath != null) {
          _previousRomPath = null;
          _finalizeTimer?.cancel();
          _finalizeTimer = Timer(const Duration(seconds: 1), () {
            if (mounted && _gameInfo.isEmpty && !_finalizing) {
              _autoFinalizePending();
            }
          });
        }
        setState(() { _gameInfo = {}; _imageBytes = null; _wheelBytes = null; _playTime = ''; _loading = false; });
        if (mounted) context.read<AppState>().setGameRunning(false);
        return;
      }

      final newName = info['name'] ?? '';
      final oldName = _gameInfo['name'] ?? '';
      // Un jeu tourne → annuler toute finalisation en attente + clear le flag
      // launching (le launch a réussi puisque le jeu apparaît).
      if (_finalizeTimer?.isActive ?? false) _finalizeTimer?.cancel();
      if (!mounted) return;
      context.read<AppState>().clearLaunchingGame();
      context.read<AppState>().setGameRunning(true);
      _previousRomPath = info['path']; // tracker l'état "running"
      setState(() { _gameInfo = info; _loading = false; });

      if (newName != oldName) {
        _imageBytes = null;
        _wheelBytes = null;
        _imageTried = false;
        _wheelTried = false;
        _fetchPlayTime();
        _reloadImages(info);
      }
      _checkManual(info);
    } catch (e) {
      setState(() => _loading = false);
    }
  }

  /// Recharge wheel + image depuis l'API (après changement de jeu ou scrap).
  /// Reset les flags et bytes avant de refetcher.
  void _reloadImages(Map<String, String> info) {
    setState(() {
      _imageBytes = null;
      _wheelBytes = null;
      _imageTried = false;
      _wheelTried = false;
    });
    _loadImagesWithFallback(info);
  }

  /// Logo : wheel puis marquee ; image : image puis thumbnail. On passe à la
  /// balise suivante quand le fichier est absent (balise remplie dans le
  /// gamelist mais fichier supprimé), au lieu de ne rien afficher.
  Future<void> _loadImagesWithFallback(Map<String, String> info) async {
    final romAtStart = info['path'];
    Future<Uint8List?> firstOf(List<String> keys) async {
      for (final k in keys) {
        final p = info[k];
        if (p == null) continue;
        final b = await _fetchImageDirect(p);
        if (b != null) return b;
      }
      return null;
    }
    final logo = await firstOf(const ['wheel', 'marquee']);
    if (!mounted || _gameInfo['path'] != romAtStart) return;
    setState(() { _wheelBytes = logo; _wheelTried = true; });
    final img = await firstOf(const ['image', 'thumbnail']);
    if (!mounted || _gameInfo['path'] != romAtStart) return;
    setState(() { _imageBytes = img; _imageTried = true; });
  }


  // Manuel réellement présent (la balise peut pointer vers un fichier supprimé)
  bool _manualAvailable = false;
  String? _manualCheckedFor;

  Future<void> _checkManual(Map<String, String> info) async {
    final manual = info['manual'];
    final key = '${info['path']}|$manual';
    if (key == _manualCheckedFor) return;
    _manualCheckedFor = key;
    if (manual == null) {
      if (_manualAvailable) setState(() => _manualAvailable = false);
      return;
    }
    setState(() => _manualAvailable = false); // grisé pendant la vérification
    final res = await checkMediaAvailable(context.read<AppState>().ssh, {'manual': manual});
    if (!mounted || _manualCheckedFor != key) return;
    setState(() => _manualAvailable = res['manual'] ?? false);
  }

  Future<void> _showManual() async {
    final path = _gameInfo['manual'];
    if (path == null) return;

    showDialog(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (_) => const SkeletonLoadingCard(label: 'Chargement du manuel...', document: true),
    );

    try {
      final bytes = await _fetchImageDirect(path);
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();

      if (bytes == null) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Impossible de charger le manuel', style: TextStyle(color: Colors.white)),
          backgroundColor: AppColors.danger,
        ));
        return;
      }

      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/manual_${DateTime.now().millisecondsSinceEpoch}.pdf');
      await file.writeAsBytes(bytes);

      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (_) => _PdfViewerScreen(filePath: file.path, title: _gameInfo['name'] ?? 'Manuel'),
        ),
      );
    } catch (e) {
      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(color: Colors.white)),
          backgroundColor: AppColors.danger,
        ));
      }
    }
  }

  // Succès du jeu en cours dans l'appli (avant : ouvrait seulement le site)
  Future<void> _openRetroAchievements() async {
    final id = cheevosIdOf(_gameInfo['cheevosId']);
    if (id <= 0) return;
    await RunningAchievementsSheet.show(
      context,
      ssh: context.read<AppState>().ssh,
      cheevosId: id,
      gameName: _gameInfo['name'] ?? '',
    );
  }

  Future<void> _openCheats() async {
    await RunningCheatsSheet.show(
      context,
      ssh: context.read<AppState>().ssh,
      core: _gameInfo['core'] ?? '',
      romPath: _gameInfo['path'] ?? '',
      gameName: _gameInfo['name'] ?? '',
      onRelaunch: () => context.read<AppState>().markLaunchingGame(holdMs: 30000),
    );
  }

  Future<void> _openShaders() async {
    await RunningShadersSheet.show(
      context,
      ssh: context.read<AppState>().ssh,
      gameName: _gameInfo['name'] ?? '',
    );
  }

  Future<void> _openSaveStates() async {
    await RunningSaveStatesSheet.show(
      context,
      ssh: context.read<AppState>().ssh,
      systemName: _gameInfo['systemName'] ?? '',
      romPath: _gameInfo['path'] ?? '',
      gameName: _gameInfo['name'] ?? '',
      emulator: _gameInfo['emulator'] ?? '',
      // relance : bloque la finalisation des scraps pendant l'arrêt/relance
      onRelaunch: () => context.read<AppState>().markLaunchingGame(holdMs: 30000),
    );
  }

  Future<void> _stopGame(AppState state) async {
    // 'stop' = arrêter le jeu ; 'off' = arrêter le jeu puis éteindre Batocera
    final choice = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Arrêter le jeu ?'),
        content: const Text('Le jeu en cours va être fermé.'),
        actionsOverflowDirection: VerticalDirection.up,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(),
            child: const Text('Annuler'),
          ),
          OutlinedButton.icon(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop('off'),
            icon: const Icon(Icons.power_settings_new_rounded, size: 16),
            label: const Text('Arrêter et éteindre Batocera'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.danger,
              side: const BorderSide(color: AppColors.danger),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop('stop'),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Arrêter'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    // Arrêt propre via hotkeygen (fonctionne pour tous les émulateurs dont Switch)
    // → l'émulateur sauvegarde comme avec la touche de sortie
    await state.ssh.execute('hotkeygen --send exit');
    await Future.delayed(const Duration(seconds: 3));
    // Si le jeu tourne encore, force kill via l'API ES
    final stillRunning = await _execDirect('curl -s http://127.0.0.1:1234/runningGame 2>/dev/null');
    if (stillRunning.isNotEmpty && stillRunning != 'null' && !stillRunning.contains('"msg"')) {
      await state.ssh.execute('curl -s http://127.0.0.1:1234/emukill');
      await Future.delayed(const Duration(seconds: 2));
    }
    if (choice == 'off') {
      // Extinction propre (comme le bouton Éteindre de l'onglet Système)
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Jeu arrêté, Batocera s\'éteint…')));
      }
      try {
        await state.ssh.execute('batocera-es-swissknife --shutdown');
      } catch (_) {}
      await state.disconnect();
      return;
    }
    await _fetchGameInfo();
  }

  // ─── Capture vidéo 30s avec déplacement vers dossier vidéos du système ────

  /// Échappe une string pour usage en argument shell entre simples quotes.
  String _shQ(String s) => "'${s.replaceAll("'", "'\\''")}'";

  /// Sanitize un nom de jeu pour en faire un nom de fichier sûr.
  String _sanitizeFilename(String name) {
    var s = name.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.isEmpty) s = 'capture';
    return s;
  }

  /// Détecte le sous-dossier vidéos du système (./media/videos ou ./videos).
  /// Retourne le chemin relatif sans slash final, ex "media/videos".
  Future<String> _detectVideosDir(String systemName) async {
    final gamelist = '/userdata/roms/$systemName/gamelist.xml';
    final raw = await _execDirect(
      "grep -oE '<video>[^<]+</video>' ${_shQ(gamelist)} 2>/dev/null | head -5",
    );
    for (final line in raw.split('\n')) {
      final m = RegExp(r'<video>([^<]+)</video>').firstMatch(line);
      if (m == null) continue;
      var p = m.group(1)!.trim();
      if (p.startsWith('./')) p = p.substring(2);
      final idx = p.lastIndexOf('/');
      if (idx > 0) return p.substring(0, idx);
    }
    return 'media/videos';
  }

  /// Cherche le `<video>` du jeu courant dans gamelist.xml.
  /// Retourne le chemin relatif (ex "./media/videos/sonic.mkv") ou null.
  Future<String?> _findExistingVideo(String systemName, String romPath) async {
    final gamelist = '/userdata/roms/$systemName/gamelist.xml';
    final romBase = romPath.split('/').last;
    const script = r'''
import xml.etree.ElementTree as ET, sys, os
try:
    t = ET.parse(sys.argv[1])
    rb = sys.argv[2]
    for g in t.findall("game"):
        p = g.find("path")
        if p is not None and p.text and os.path.basename(p.text) == rb:
            v = g.find("video")
            if v is not None and v.text and v.text.strip():
                print(v.text.strip())
                sys.exit(0)
except Exception:
    pass
''';
    // Écrit le script dans /tmp, l'exécute, le supprime — évite les pb de quoting bash
    final tmpScript = '/tmp/.batoremote_findvid_${DateTime.now().millisecondsSinceEpoch}.py';
    await _writeRemoteFile(tmpScript, script);
    final out = await _execDirect(
      'python3 ${_shQ(tmpScript)} ${_shQ(gamelist)} ${_shQ(romBase)} 2>/dev/null; rm -f ${_shQ(tmpScript)}',
    );
    return out.trim().isEmpty ? null : out.trim();
  }

  /// Écrit du contenu texte dans un fichier distant via base64 (safe pour scripts).
  Future<void> _writeRemoteFile(String path, String content) async {
    // SFTP : pas de limite de taille (une longue commande « echo base64 »
    // fait couper la connexion par le serveur SSH de Batocera au-delà de ~9 Ko)
    await context.read<AppState>().ssh.writeFileBytes(path, Uint8List.fromList(utf8.encode(content)));
  }

  // ─── Système de scraps "pending" ──────────────────────────────────────────
  // Quand l'utilisateur scrappe pendant un jeu, on ne peut pas écrire dans
  // gamelist.xml immédiatement car ES écrasera nos balises au quit du jeu
  // (il réécrit le fichier depuis sa mémoire pour mettre à jour gametime/
  // lastplayed/playcount). On stocke donc les balises dans /userdata/system
  // et on les applique automatiquement quand le jeu se termine.
  // La logique métier est dans PendingScrapService (lib/services/).

  /// Wrapper pour la sauvegarde d'un pending (utilisé depuis _finishCapture
  /// et _scrapScreenshot).
  Future<bool> _savePending({
    required String systemName,
    required String romPath,
    required String gameName,
    required Map<String, String> tags,
  }) async {
    return context.read<AppState>().pendingService.savePending(
      systemName: systemName,
      romPath: romPath,
      gameName: gameName,
      tags: tags,
    );
  }

  /// Auto-finalisation : appelée à la transition jeu → idle ou au démarrage.
  Future<void> _autoFinalizePending() async {
    if (_finalizing) return; // évite réentrance
    final state = context.read<AppState>();
    // Si un launch est en cours via l'app, on ne finalise pas maintenant :
    // reloadgames annulerait le launch. On retentera quand le launch sera
    // confirmé (jeu détecté → flag clear) puis sortie du nouveau jeu.
    if (state.isLaunchingGame) return;
    _finalizing = true;
    try {
      // Re-check tardif : un jeu a-t-il été lancé entre la transition et
      // l'expiration du débounce ?
      if (_gameInfo.isNotEmpty) return;
      final files = await state.pendingService.listPendingFiles();
      if (files.isEmpty) return;
      final n = await state.pendingService.finalizePending();
      if (mounted) {
        setState(() => _hasPendingScrap = false);
        if (n > 0) {
          _showSuccess(n == 1
              ? 'Scrap finalisé dans le gamelist'
              : '$n scraps finalisés dans le gamelist');
        }
      }
    } finally {
      _finalizing = false;
    }
  }

  /// Workflow complet : capture 30s + déplacement + update gamelist.
  Future<void> _captureVideo30s(AppState state) async {
    if (_capturing) return;
    final gameName = _gameInfo['name'] ?? '';
    final systemName = _gameInfo['systemName'] ?? '';
    final romPath = _gameInfo['path'] ?? '';
    if (gameName.isEmpty || systemName.isEmpty || romPath.isEmpty) {
      _showError('Infos du jeu incomplètes');
      return;
    }

    // Cherche une vidéo existante : si oui, on récupère son nom pour réutiliser exactement
    // le même chemin (et garder la cohérence avec le gamelist).
    final existingVideo = await _findExistingVideo(systemName, romPath);
    if (!mounted) return;
    String? overridePath; // null = on génère <gameName>.mkv
    if (existingVideo != null) {
      final ok = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('Vidéo existante'),
          content: Text(
            'Le jeu "$gameName" a déjà une vidéo :\n$existingVideo\n\n'
            'La remplacer (le nom de fichier sera conservé) ?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(false),
              child: const Text('Annuler'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(true),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.orangeAccent),
              child: const Text('Remplacer'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      overridePath = existingVideo; // on réutilisera ce nom exact
    }

    setState(() {
      _capturing = true;
      _captureCancelled = false;
      _captureRemaining = 30;
    });
    try {
      await state.ssh.startRecord();
    } catch (e) {
      if (mounted) _showError('Erreur démarrage : ${e.toString().replaceFirst('Exception: ', '')}');
      setState(() => _capturing = false);
      return;
    }

    _captureTimer = Timer.periodic(const Duration(seconds: 1), (t) async {
      if (!mounted) { t.cancel(); return; }
      if (_captureCancelled) { t.cancel(); return; }
      setState(() => _captureRemaining--);
      if (_captureRemaining <= 0) {
        t.cancel();
        await _finishCapture(state, gameName, systemName, romPath, overridePath);
      }
    });
  }

  Future<void> _cancelCapture(AppState state) async {
    _captureCancelled = true;
    _captureTimer?.cancel();
    setState(() => _capturing = false);
    try {
      await state.ssh.execute('batocera-record stop');
      await Future.delayed(const Duration(milliseconds: 500));
      // client.execute() direct car la commande contient des single quotes
      final s = await state.ssh.client!.execute(
        "mkv=\$(ls -t /userdata/recordings/*.mkv 2>/dev/null | grep -v '\\.tmp\\.mkv\$' | head -1); "
        "[ -n \"\$mkv\" ] && rm -f \"\$mkv\" \"\${mkv%.mkv}.tmp.mkv\" 2>/dev/null",
      );
      await s.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await s.done;
      _showSuccess('Capture annulée');
    } catch (_) {}
  }

  Future<void> _finishCapture(AppState state, String gameName,
      String systemName, String romPath, String? overridePath) async {
    // UI optimiste : on sort du mode "capturing" tout de suite pour que le
    // compteur disparaisse, puis on affiche un snackbar provisoire pendant
    // que le post-traitement (stop, mv, pending) se fait en arrière-plan.
    if (mounted) setState(() => _capturing = false);
    _showInfo('Traitement de la vidéo…');

    try {
      await state.ssh.execute('batocera-record stop');

      // Détermine destDir, fileName, destPath, videoRelPath en fonction du cas
      final String videosDir;
      final String fileName;
      if (overridePath != null) {
        // Réutilise le chemin exact de la vidéo existante (relatif au système)
        var rel = overridePath;
        if (rel.startsWith('./')) rel = rel.substring(2);
        final lastSlash = rel.lastIndexOf('/');
        if (lastSlash > 0) {
          videosDir = rel.substring(0, lastSlash);
          fileName = rel.substring(lastSlash + 1);
        } else {
          videosDir = await _detectVideosDir(systemName);
          fileName = rel;
        }
      } else {
        videosDir = await _detectVideosDir(systemName);
        fileName = '${_sanitizeFilename(gameName)}.mkv';
      }
      final destDir = '/userdata/roms/$systemName/$videosDir';
      final destPath = '$destDir/$fileName';

      // Courte attente de la fin du remux ffmpeg (max ~3s) pour éviter la race
      // entre notre `mv` et le `mv` du remux. Au-delà on tue ffmpeg et on prend
      // le fichier source non-réindexé (lecture linéaire OK, seek dégradé).
      bool ffmpegRunning = true;
      for (int i = 0; i < 6 && ffmpegRunning; i++) {
        await Future.delayed(const Duration(milliseconds: 500));
        final r = await _execDirect(
          "pgrep -f 'ffmpeg.*tmp.mkv' >/dev/null 2>&1 && echo R || echo D");
        ffmpegRunning = r.contains('R');
      }
      if (ffmpegRunning) {
        // ffmpeg pas encore fini → on le tue pour éviter la race au mv
        await _execDirect("pkill -9 -f 'ffmpeg.*tmp.mkv' 2>/dev/null; rm -f /userdata/recordings/*.tmp.mkv 2>/dev/null");
      }

      final mkv = await _execDirect(
        "ls -t /userdata/recordings/*.mkv 2>/dev/null | grep -v '\\.tmp\\.mkv\$' | head -1",
      );
      if (mkv.trim().isEmpty) {
        _showError('Fichier capture introuvable');
        return;
      }

      // mkdir + mv via client.execute() direct pour éviter le wrapping bash -l -c '...'
      // qui casserait le quoting des chemins contenant des espaces ou apostrophes.
      final src = mkv.trim();
      final mvSession = await state.ssh.client!.execute(
        'mkdir -p ${_shQ(destDir)} && mv -f ${_shQ(src)} ${_shQ(destPath)}',
      );
      await mvSession.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await mvSession.done;

      // Met à jour gamelist.xml uniquement si nouvelle vidéo (sinon le chemin n'a pas changé)
      // On ne peut PAS écrire dans gamelist.xml directement pendant qu'un jeu tourne :
      // ES réécrit le fichier au quit avec son état mémoire et nos balises sont perdues.
      // On stocke donc en pending et on applique au quit du jeu (auto-détecté).
      if (overridePath == null) {
        final videoRelPath = './$videosDir/$fileName';
        await _savePending(
          systemName: systemName,
          romPath: romPath,
          gameName: gameName,
          tags: {'video': videoRelPath},
        );
        if (mounted) setState(() => _hasPendingScrap = true);
      }

      if (mounted) {
        if (overridePath == null) {
          _showSuccess('Vidéo enregistrée : $videosDir/$fileName\n'
              'Sera finalisée à la sortie du jeu');
        } else {
          _showSuccess('Vidéo remplacée : $videosDir/$fileName');
        }
      }
    } catch (e) {
      if (mounted) _showError('Erreur : $e');
    }
  }

  // ─── Scrap screenshot ─────────────────────────────────────────────────────

  /// Détecte le sous-dossier images du système (./media/screenshots ou ./images).
  /// Retourne le chemin relatif sans slash final.
  Future<String> _detectImagesDir(String systemName) async {
    final gamelist = '/userdata/roms/$systemName/gamelist.xml';
    // On regarde plusieurs balises image susceptibles de pointer vers le dossier
    final raw = await _execDirect(
      "grep -oE '<(image|screenshot|thumbnail)>[^<]+</\\1>' ${_shQ(gamelist)} 2>/dev/null | head -10",
    );
    for (final line in raw.split('\n')) {
      final m = RegExp(r'<(?:image|screenshot|thumbnail)>([^<]+)<').firstMatch(line);
      if (m == null) continue;
      var p = m.group(1)!.trim();
      if (p.startsWith('./')) p = p.substring(2);
      final idx = p.lastIndexOf('/');
      if (idx > 0) return p.substring(0, idx);
    }
    return 'media/screenshots'; // convention par défaut Batocera moderne
  }

  /// Cherche les chemins existants `<image>` et `<screenshot>` dans gamelist.xml.
  /// Retourne (imagePath, screenshotPath) — null si absent.
  Future<(String?, String?)> _findExistingImages(String systemName, String romPath) async {
    final gamelist = '/userdata/roms/$systemName/gamelist.xml';
    final romBase = romPath.split('/').last;
    const script = r'''
import xml.etree.ElementTree as ET, sys, os
try:
    t = ET.parse(sys.argv[1])
    rb = sys.argv[2]
    for g in t.findall("game"):
        p = g.find("path")
        if p is not None and p.text and os.path.basename(p.text) == rb:
            img = g.find("image")
            scr = g.find("screenshot")
            print((img.text if img is not None and img.text else "") + "\n" +
                  (scr.text if scr is not None and scr.text else ""))
            sys.exit(0)
except Exception:
    pass
print("\n")
''';
    final tmpScript = '/tmp/.batoremote_findimg_${DateTime.now().millisecondsSinceEpoch}.py';
    await _writeRemoteFile(tmpScript, script);
    final out = await _execDirect(
      'python3 ${_shQ(tmpScript)} ${_shQ(gamelist)} ${_shQ(romBase)} 2>/dev/null; rm -f ${_shQ(tmpScript)}',
    );
    final lines = out.split('\n');
    final img = (lines.isNotEmpty && lines[0].trim().isNotEmpty) ? lines[0].trim() : null;
    final scr = (lines.length > 1 && lines[1].trim().isNotEmpty) ? lines[1].trim() : null;
    return (img, scr);
  }

  /// Workflow complet screenshot : capture + déplacement + update gamelist (image + screenshot).
  Future<void> _scrapScreenshot(AppState state) async {
    if (_capturing) return;
    final gameName = _gameInfo['name'] ?? '';
    final systemName = _gameInfo['systemName'] ?? '';
    final romPath = _gameInfo['path'] ?? '';
    if (gameName.isEmpty || systemName.isEmpty || romPath.isEmpty) {
      _showError('Infos du jeu incomplètes');
      return;
    }

    // 1. Vérifier si <image> existe → confirmation
    //    (<screenshot> orphelin sans <image> = pas bloquant, on l'écrase silencieusement)
    final (existingImg, existingScr) = await _findExistingImages(systemName, romPath);
    if (existingImg != null) {
      final ok = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('Image existante'),
          content: Text(
            'Le jeu "$gameName" a déjà une image scrapée :\n$existingImg\n\n'
            'La remplacer (le nom de fichier sera conservé) ?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(false),
              child: const Text('Annuler'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(true),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.orangeAccent),
              child: const Text('Remplacer'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }

    setState(() => _capturing = true); // bloque le menu pendant le scrap

    try {
      // 2. Lance le screenshot Batocera
      // batocera-screenshot dépose un png dans /userdata/screenshots avec timestamp
      // On note la liste avant pour identifier le nouveau fichier après
      final beforeRaw = await _execDirect(
        "ls -t /userdata/screenshots/*.png 2>/dev/null | head -5",
      );
      final beforeSet = beforeRaw.split('\n').map((s) => s.trim()).toSet();

      await state.ssh.screenshot();
      await Future.delayed(const Duration(milliseconds: 1200));

      // 3. Trouver le nouveau png
      final afterRaw = await _execDirect(
        "ls -t /userdata/screenshots/*.png 2>/dev/null | head -5",
      );
      String? newShot;
      for (final line in afterRaw.split('\n')) {
        final p = line.trim();
        if (p.isEmpty) continue;
        if (!beforeSet.contains(p)) { newShot = p; break; }
      }
      if (newShot == null) {
        _showError('Screenshot introuvable');
        if (mounted) setState(() => _capturing = false);
        return;
      }

      // 4. Déterminer destDir + fileName (réutilise existant, sinon génère)
      String? overrideRel = existingImg;
      final String imagesDir;
      final String fileName;
      if (overrideRel != null) {
        var rel = overrideRel;
        if (rel.startsWith('./')) rel = rel.substring(2);
        final lastSlash = rel.lastIndexOf('/');
        if (lastSlash > 0) {
          imagesDir = rel.substring(0, lastSlash);
          fileName = rel.substring(lastSlash + 1);
        } else {
          imagesDir = await _detectImagesDir(systemName);
          fileName = rel;
        }
      } else {
        imagesDir = await _detectImagesDir(systemName);
        fileName = '${_sanitizeFilename(gameName)}-image.png';
      }
      final destDir = '/userdata/roms/$systemName/$imagesDir';
      final destPath = '$destDir/$fileName';

      // 5. mkdir + mv (client.execute() direct pour éviter le wrapping bash)
      final mvSession = await state.ssh.client!.execute(
        'mkdir -p ${_shQ(destDir)} && mv -f ${_shQ(newShot)} ${_shQ(destPath)}',
      );
      await mvSession.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await mvSession.done;

      final relPath = './$imagesDir/$fileName';
      // Si <image> existait déjà : on a juste écrasé le fichier, le chemin gamelist
      // est inchangé. Sinon on crée le tag <image>.
      final isNewEntry = (existingImg == null);
      if (isNewEntry) {
        await _savePending(
          systemName: systemName,
          romPath: romPath,
          gameName: gameName,
          tags: {'image': relPath},
        );
        if (mounted) setState(() => _hasPendingScrap = true);
      }

      // Charge le nouveau PNG directement via SFTP (depuis destPath) pour éviter
      // tout cache de l'API EmulationStation qui n'a pas encore vu le nouveau gamelist.
      Uint8List? newBytes;
      try {
        newBytes = await state.ssh.downloadFile(destPath);
      } catch (_) {}

      if (mounted) {
        if (isNewEntry) {
          _showSuccess('Screenshot enregistré : $imagesDir/$fileName\n'
              'Sera finalisé à la sortie du jeu');
        } else {
          _showSuccess('Screenshot remplacé : $imagesDir/$fileName');
        }
        // Met à jour _gameInfo (chemins) et injecte directement les bytes pour
        // afficher le nouveau visuel sans repasser par l'API ES.
        final updated = Map<String, String>.from(_gameInfo);
        updated['image'] = relPath;
        setState(() {
          _gameInfo = updated;
          if (newBytes != null && newBytes.isNotEmpty) {
            _imageBytes = newBytes;
            _imageTried = true;
          } else {
            _reloadImages(updated); // fallback si SFTP a échoué
          }
        });
      }
    } catch (e) {
      if (mounted) _showError('Erreur : $e');
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Row(children: [
        const Icon(Icons.error_rounded, color: AppColors.danger, size: 18),
        const SizedBox(width: 10),
        Expanded(child: Text(msg, style: const TextStyle(color: Colors.white))),
      ]),
      backgroundColor: AppColors.surface,
      behavior: SnackBarBehavior.floating,
    ));
  }

  void _showSuccess(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Row(children: [
        const Icon(Icons.check_circle_rounded, color: AppColors.success, size: 18),
        const SizedBox(width: 10),
        Expanded(child: Text(msg, style: const TextStyle(color: Colors.white))),
      ]),
      backgroundColor: AppColors.surface,
      behavior: SnackBarBehavior.floating,
    ));
  }

  void _showInfo(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Row(children: [
        const SizedBox(
          width: 18, height: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.lightBlueAccent),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(msg, style: const TextStyle(color: Colors.white))),
      ]),
      backgroundColor: AppColors.surface,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final hasGame = _gameInfo.isNotEmpty;
    final hasManual = _gameInfo.containsKey('manual') && _manualAvailable;
    // Même règle qu'ES : identifiant > 0 (avant : présent = allumé, même « 0 »)
    final hasCheevos = cheevosIdOf(_gameInfo['cheevosId']) > 0;

    final isLibretro = (_gameInfo['emulator'] ?? 'libretro') == 'libretro';
    final sysName = _gameInfo['systemName'] ?? '';
    final tint = systemTint(sysName);
    final rating = double.tryParse(_gameInfo['rating'] ?? '');
    final subtitleParts = <String>[
      if (sysName.isNotEmpty) sysName,
      if ((_gameInfo['developer'] ?? '').isNotEmpty) _gameInfo['developer']!,
    ];

    // Couleur dominante de l'image du jeu (contour lumineux de la vitrine)
    if (!identical(_imageBytes, _ambientSrc)) {
      final src = _imageBytes;
      _ambientSrc = src;
      AmbientColor.of(src).then((c) {
        if (mounted && identical(_ambientSrc, src)) setState(() => _ambient = c);
      });
    }
    final glow = UiPrefs.glow.value ? _ambient : null;
    return Scaffold(
      body: AmbientBackdrop(
        image: state.isConnected && hasGame ? _imageBytes : null,
        child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TabHeader(
              title: 'Jeu en cours',
              subtitle: 'Actualisation auto · 5 s',
              actions: [
                HeaderIconButton(icon: Icons.refresh_rounded, busy: _loading, onTap: _fetchGameInfo),
              ],
            ),
            Expanded(
              child: !state.isConnected
                  ? const _EmptyState(icon: Icons.wifi_off_rounded, message: 'Non connecté')
                  : !hasGame
                      ? const _EmptyState(icon: Icons.sports_esports_outlined, message: 'Aucun jeu en cours')
                      : SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // ── Vitrine : image + logo + infos ──
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 500),
                                decoration: BoxDecoration(
                                  color: AppColors.surface.withValues(alpha: 0.85),
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(color: glow?.withValues(alpha: 0.55) ?? AppColors.border),
                                  boxShadow: [
                                    if (glow != null)
                                      BoxShadow(color: glow.withValues(alpha: 0.28), blurRadius: 28, spreadRadius: -4),
                                  ],
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                  AspectRatio(
                                    aspectRatio: 16 / 9,
                                    child: Stack(fit: StackFit.expand, children: [
                                      if (_imageBytes != null)
                                        Image.memory(_imageBytes!, fit: BoxFit.cover, gaplessPlayback: true)
                                      else
                                        DecoratedBox(
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [tint, Color.alphaBlend(Colors.black.withValues(alpha: 0.7), tint)],
                                            ),
                                          ),
                                          child: ((_gameInfo.containsKey('image') && !_imageTried) || (_gameInfo.containsKey('wheel') && !_wheelTried))
                                              ? const SkeletonBox(height: double.infinity, radius: 0)
                                              : null,
                                        ),
                                      const DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [Colors.transparent, AppColors.surface],
                                            stops: [0.45, 1.0],
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        top: 10,
                                        left: 10,
                                        child: Container(
                                          height: 26,
                                          padding: const EdgeInsets.symmetric(horizontal: 10),
                                          decoration: BoxDecoration(
                                            color: Colors.black.withValues(alpha: 0.5),
                                            borderRadius: BorderRadius.circular(13),
                                          ),
                                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                                            const _PulsingDot(color: AppColors.danger),
                                            const SizedBox(width: 6),
                                            Text(
                                              _playTime.isNotEmpty ? 'EN COURS · $_playTime' : 'EN COURS',
                                              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                                            ),
                                          ]),
                                        ),
                                      ),
                                      if (_wheelBytes != null)
                                        Positioned(
                                          left: 14,
                                          bottom: 8,
                                          height: 58,
                                          width: 220,
                                          child: Align(
                                            alignment: Alignment.bottomLeft,
                                            child: Image.memory(_wheelBytes!, fit: BoxFit.contain, alignment: Alignment.bottomLeft),
                                          ),
                                        ),
                                    ]),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                      Text(_gameInfo['name'] ?? 'Jeu inconnu',
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(color: AppColors.text, fontSize: 18, fontWeight: FontWeight.w700)),
                                      if (subtitleParts.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 2),
                                          child: Text(subtitleParts.join(' · '),
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
                                        ),
                                      const SizedBox(height: 10),
                                      Wrap(spacing: 6, runSpacing: 6, children: [
                                        if ((_gameInfo['genre'] ?? '').isNotEmpty)
                                          InfoChip(icon: Icons.category_rounded, label: _gameInfo['genre']!),
                                        if ((_gameInfo['players'] ?? '').isNotEmpty)
                                          InfoChip(icon: Icons.group_rounded, label: '${_gameInfo['players']} joueur(s)'),
                                        if (rating != null)
                                          InfoChip(icon: Icons.star_rounded, label: '${(rating * 100).toStringAsFixed(0)} %', color: AppColors.warning),
                                        if ((_gameInfo['emulator'] ?? '').isNotEmpty)
                                          InfoChip(
                                              icon: Icons.memory_rounded,
                                              label: (_gameInfo['core'] ?? '').isNotEmpty
                                                  ? '${_gameInfo['emulator']} · ${_gameInfo['core']}'
                                                  : _gameInfo['emulator']!),
                                      ]),
                                      const SizedBox(height: 12),
                                      SizedBox(
                                        width: double.infinity,
                                        child: OutlinedButton.icon(
                                          onPressed: _gameJson.isEmpty ? null : _openGamePage,
                                          icon: const Icon(Icons.info_outline_rounded, size: 18),
                                          label: const Text('Voir la fiche du jeu'),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: AppColors.text,
                                            side: const BorderSide(color: AppColors.borderStrong),
                                            padding: const EdgeInsets.symmetric(vertical: 11),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                          ),
                                        ),
                                      ),
                                    ]),
                                  ),
                                ]),
                              ),

                              // ── Actions ──
                              const SizedBox(height: 10),
                              GridView.count(
                                crossAxisCount: 3,
                                shrinkWrap: true,
                                padding: EdgeInsets.zero,
                                physics: const NeverScrollableScrollPhysics(),
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                childAspectRatio: 1.15,
                                children: [
                                  ActionTile(icon: Icons.emoji_events_rounded, label: 'Succès', color: AppColors.warning,
                                      onTap: hasCheevos ? _openRetroAchievements : null),
                                  ActionTile(icon: Icons.menu_book_rounded, label: 'Manuel', color: UiColors.info,
                                      onTap: hasManual ? _showManual : null),
                                  ActionTile(icon: Icons.save_rounded, label: 'Sauvegardes', color: AppColors.success,
                                      onTap: _openSaveStates),
                                  ActionTile(icon: Icons.auto_fix_high_rounded, label: 'Triche', color: UiColors.purple,
                                      onTap: isLibretro ? _openCheats : null),
                                  ActionTile(icon: Icons.tv_rounded, label: 'Shaders', color: UiColors.cyan,
                                      onTap: isLibretro ? _openShaders : null),
                                  ActionTile(icon: Icons.stop_circle_rounded, label: 'Arrêter', color: AppColors.danger,
                                      onTap: () => _stopGame(state)),
                                ],
                              ),

                              // ── Stats CPU / RAM ──
                              if (_cpuTemp > 0 || _cpuUsage > 0 || _ramTotal > 0) ...[
                                const SectionLabel('Batocera en direct', icon: Icons.monitor_heart_rounded),
                                UiCard(
                                  child: Column(children: [
                                    if (_cpuTemp > 0)
                                      StatBar(
                                        icon: Icons.thermostat_rounded,
                                        label: 'Température CPU',
                                        value: '${_cpuTemp.toStringAsFixed(1)} °C',
                                        ratio: _cpuTemp / 100,
                                        color: _cpuTemp < 60 ? AppColors.success : _cpuTemp < 80 ? AppColors.warning : AppColors.danger,
                                      ),
                                    if (_cpuTemp > 0 && (_cpuUsage > 0 || _ramTotal > 0)) const SizedBox(height: 12),
                                    if (_cpuUsage > 0)
                                      StatBar(
                                        icon: Icons.developer_board_rounded,
                                        label: 'Processeur',
                                        value: '${_cpuUsage.toStringAsFixed(0)} %',
                                        ratio: _cpuUsage / 100,
                                        color: _cpuUsage < 60 ? UiColors.info : _cpuUsage < 85 ? AppColors.warning : AppColors.danger,
                                      ),
                                    if (_cpuUsage > 0 && _ramTotal > 0) const SizedBox(height: 12),
                                    if (_ramTotal > 0)
                                      StatBar(
                                        icon: Icons.storage_rounded,
                                        label: 'Mémoire',
                                        value: '$_ramUsed / $_ramTotal Mo',
                                        ratio: _ramUsed / _ramTotal,
                                        color: AppColors.success,
                                      ),
                                  ]),
                                ),
                              ],

                              // ── Scrap automatique (vidéo / screenshot) ──
                              const SectionLabel('Scrap automatique', icon: Icons.auto_awesome_rounded),
                              if (_capturing)
                                SizedBox(
                                  height: 44,
                                  child: OutlinedButton.icon(
                                    onPressed: () => _cancelCapture(state),
                                    icon: const Icon(Icons.cancel_rounded, size: 16),
                                    label: Text('Annuler capture (${_captureRemaining}s)'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppColors.warning,
                                      side: const BorderSide(color: AppColors.warning),
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    ),
                                  ),
                                )
                              else
                                Row(children: [
                                  Expanded(
                                    child: _ScrapButton(
                                      icon: Icons.videocam_rounded,
                                      label: 'Vidéo 30 s',
                                      onTap: () => _captureVideo30s(state),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _ScrapButton(
                                      icon: Icons.photo_camera_rounded,
                                      label: 'Screenshot',
                                      onTap: () => _scrapScreenshot(state),
                                    ),
                                  ),
                                ]),
                            ],
                          ),
                        ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _ScrapButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ScrapButton({required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          height: 44,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, size: 18, color: AppColors.accent),
            const SizedBox(width: 8),
            Text(label, style: const TextStyle(color: AppColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}

// ─── Visionneuse PDF ─────────────────────────────────────────────────────────

class _PdfViewerScreen extends StatefulWidget {
  final String filePath;
  final String title;
  const _PdfViewerScreen({required this.filePath, required this.title});

  @override
  State<_PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<_PdfViewerScreen> {
  int _totalPages = 0;
  int _currentPage = 0;
  bool _isReady = false;
  PDFViewController? _controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.appBar,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white),
                overflow: TextOverflow.ellipsis),
            if (_totalPages > 0)
              Text('Page ${_currentPage + 1} / $_totalPages',
                  style: const TextStyle(fontSize: 11, color: Colors.white38)),
          ],
        ),
        actions: [
          if (_totalPages > 1) ...[
            IconButton(
              icon: const Icon(Icons.arrow_back_ios_rounded, color: Colors.white54, size: 18),
              onPressed: _currentPage > 0 ? () => _controller?.setPage(_currentPage - 1) : null,
            ),
            IconButton(
              icon: const Icon(Icons.arrow_forward_ios_rounded, color: Colors.white54, size: 18),
              onPressed: _currentPage < _totalPages - 1 ? () => _controller?.setPage(_currentPage + 1) : null,
            ),
          ],
        ],
      ),
      body: Stack(
        children: [
          PDFView(
            filePath: widget.filePath,
            enableSwipe: true,
            swipeHorizontal: false,
            autoSpacing: true,
            pageFling: true,
            pageSnap: true,
            defaultPage: 0,
            fitPolicy: FitPolicy.BOTH,
            onRender: (pages) => setState(() { _totalPages = pages ?? 0; _isReady = true; }),
            onPageChanged: (page, total) => setState(() { _currentPage = page ?? 0; _totalPages = total ?? 0; }),
            onViewCreated: (controller) => _controller = controller,
            onError: (error) => ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Erreur PDF : $error', style: const TextStyle(color: Colors.white)), backgroundColor: AppColors.danger),
            ),
          ),
          if (!_isReady)
            const Center(child: SkeletonDocument(width: 220)),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String message;
  const _EmptyState({required this.icon, required this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 64, color: Colors.white.withValues(alpha: 0.1)),
          const SizedBox(height: 16),
          Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 16)),
        ],
      ),
    );
  }
}

class _PulsingDot extends StatefulWidget {
  final Color color;
  const _PulsingDot({required this.color});

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot> with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 800))
      ..repeat(reverse: true);
    _anim = Tween(begin: 0.3, end: 1.0).animate(_ctrl);
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _anim,
      child: Container(width: 8, height: 8, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle)),
    );
  }
}
