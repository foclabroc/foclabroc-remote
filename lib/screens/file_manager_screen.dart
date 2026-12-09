import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:flutter_pdfview/flutter_pdfview.dart';
import 'package:video_player/video_player.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:dartssh2/dartssh2.dart' show SftpClient;
import '../models/app_state.dart';
import '../widgets/back_handler.dart';
import '../widgets/in_app_file_picker.dart';
import '../theme/app_theme.dart';
import '../widgets/ui_kit.dart';
import '../services/media_server.dart';

/// Levée depuis le callback `onProgress` d'un transfert (download ou upload)
/// pour l'interrompre immédiatement (dès le prochain paquet) quand
/// l'utilisateur annule, sans attendre la fin du fichier en cours.
class _TransferCancelledException implements Exception {
  const _TransferCancelledException();
}

/// Met un chemin entre guillemets pour une commande passée à
/// `ssh.execute()` (qui l'enveloppe dans `bash -l -c '…'`). Protège les
/// apostrophes (`Assassin's Creed`), `"`, `$`, `\`` et `\\`.
String _shq(String path) {
  final inner = path
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll(r'$', r'\$')
      .replaceAll('`', r'\`');
  return '"${inner.replaceAll("'", "'\\''")}"';
}

class FileManagerScreen extends StatefulWidget {
  final String initialPath;
  const FileManagerScreen({super.key, this.initialPath = '/userdata'});

  @override
  State<FileManagerScreen> createState() => _FileManagerScreenState();
}

class _FileManagerScreenState extends State<FileManagerScreen> {
  late String _currentPath;
  List<_FileItem> _items = [];
  bool _loading = false;
  String? _error;
  String? _downloading;
  double? _downloadProgress; // 0.0 à 1.0, null = indéterminé
  bool _uploading = false;
  double _uploadProgress = 0.0;
  String _uploadingFileName = '';
  int _uploadCurrentFile = 0;
  int _uploadTotalFiles = 0;
  final List<String> _breadcrumbs = ['/userdata'];

  // Sélection multiple
  final Set<String> _selected = {};
  bool get _selectionMode => _selected.isNotEmpty;

  // Presse-papiers
  // Partagé entre tous les dossiers ouverts : chaque dossier est un nouvel
  // écran, avant le presse-papiers restait dans le dossier d'origine et on
  // ne pouvait pas coller ailleurs.
  static List<_FileItem> _clipboard = [];
  static bool _clipboardIsCut = false;

  // Raccourcis (pastilles en haut de l'écran)
  static const _shortcuts = <(String, IconData, String)>[
    ('roms', Icons.sports_esports_rounded, '/userdata/roms'),
    ('bios', Icons.memory_rounded, '/userdata/bios'),
    ('saves', Icons.save_rounded, '/userdata/saves'),
    ('screenshots', Icons.photo_camera_rounded, '/userdata/screenshots'),
    ('recordings', Icons.videocam_rounded, '/userdata/recordings'),
    ('music', Icons.music_note_rounded, '/userdata/music'),
    ('themes', Icons.palette_rounded, '/userdata/themes'),
    ('system', Icons.settings_rounded, '/userdata/system'),
  ];

  static const _imageExts = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'];
  static const _videoExts = ['mp4', 'mkv', 'avi', 'mov', 'webm', 'flv', 'm4v'];
  static const _audioExts = ['mp3', 'wav', 'ogg', 'flac', 'm4a', 'opus', 'aac'];
  static const _pdfExts = ['pdf'];
  static const _textExts = ['txt', 'cfg', 'conf', 'ini', 'log', 'sh', 'xml', 'json', 'yaml', 'yml', 'md'];
  static const _editableExts = ['txt', 'cfg', 'conf', 'ini', 'log', 'sh', 'xml', 'json', 'yaml', 'yml', 'md'];

  @override
  void initState() {
    super.initState();
    _currentPath = widget.initialPath;
    TabBackHandler.register(7, _handleBack);
    // Réinitialise l'état upload au démarrage
    _uploading = false;
    _uploadProgress = 0.0;
    _uploadingFileName = '';
    _uploadCurrentFile = 0;
    _uploadTotalFiles = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<AppState>().addListener(_onConnectionChange);
      final state = context.read<AppState>();
      if (state.isConnected) _loadDir(_currentPath);
    });
  }

  bool _handleBack() {
    if (_selected.isNotEmpty) {
      setState(() => _selected.clear());
      return true;
    }
    if (_currentPath != '/userdata') {
      Navigator.maybePop(context);
      return true;
    }
    return false;
  }

  void _onConnectionChange() {
    final state = context.read<AppState>();
    if (state.isConnected && _items.isEmpty && !_loading) {
      _loadDir(_currentPath);
    }
  }

  @override
  void dispose() {
    TabBackHandler.unregister(7);
    context.read<AppState>().removeListener(_onConnectionChange);
    super.dispose();
  }

  String _ext(String name) => name.contains('.') ? name.split('.').last.toLowerCase() : '';
  bool _isImage(String name) => _imageExts.contains(_ext(name));
  bool _isVideo(String name) => _videoExts.contains(_ext(name));
  bool _isAudio(String name) => _audioExts.contains(_ext(name));
  bool _isText(String name) => _textExts.contains(_ext(name));
  bool _isEditable(String name) => _editableExts.contains(_ext(name));
  bool _isOpenable(String name) => _isImage(name) || _isVideo(name) || _isAudio(name) || _isText(name);

  Future<void> _loadDir(String path) async {
    final state = context.read<AppState>();
    if (!state.isConnected) return;
    setState(() { _loading = true; _error = null; _selected.clear(); });
    try {
      final raw = await state.ssh.execute('ls -lAL --time-style="+%d/%m/%Y" ${_shq(path)} 2>/dev/null');
      final items = <_FileItem>[];
      for (final line in raw.split('\n')) {
        if (line.isEmpty || line.startsWith('total')) continue;
        final item = _FileItem.parse(line, path);
        if (item != null) items.add(item);
      }
      items.sort((a, b) {
        if (a.isDir && !b.isDir) return -1;
        if (!a.isDir && b.isDir) return 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      setState(() { _items = items; _currentPath = path; _loading = false; });
    } catch (e) {
      setState(() { _error = 'Erreur : $e'; _loading = false; });
    }
  }

  Future<void> _navigate(String path) async {
    if (path == _currentPath) return;
    // Utilise Navigator.push pour que le bouton retour Android fonctionne naturellement
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => FileManagerScreen(initialPath: path),
    ));
    // Au retour : un élément a pu être collé/déplacé depuis le sous-dossier,
    // et le bouton Coller doit refléter le presse-papiers partagé.
    if (mounted) _loadDir(_currentPath);
  }

  void _goUp() {
    if (_currentPath == '/userdata') return;
    Navigator.maybePop(context);
  }


  void _toggleSelect(_FileItem item) {
    setState(() {
      if (_selected.contains(item.fullPath)) {
        _selected.remove(item.fullPath);
      } else {
        _selected.add(item.fullPath);
      }
    });
  }

  void _selectAll() {
    setState(() {
      if (_selected.length == _items.length) {
        _selected.clear();
      } else {
        _selected.addAll(_items.map((i) => i.fullPath));
      }
    });
  }

  List<_FileItem> get _selectedItems =>
      _items.where((i) => _selected.contains(i.fullPath)).toList();

  void _onItemTap(_FileItem item) {
    if (_selectionMode) {
      _toggleSelect(item);
    } else if (item.isDir) {
      _navigate(item.fullPath);
    } else {
      _showFileOptions(item);
    }
  }

  void _onItemLongPress(_FileItem item) {
    if (!_selected.contains(item.fullPath)) {
      setState(() => _selected.add(item.fullPath));
    }
  }

  // ─── Actions sélection ───────────────────────────────────────────────────

  void _copySelected() {
    _clipboard = List.from(_selectedItems);
    _clipboardIsCut = false;
    setState(() => _selected.clear());
    _showSnack('${_clipboard.length} élément(s) copié(s)');
  }

  void _cutSelected() {
    _clipboard = List.from(_selectedItems);
    _clipboardIsCut = true;
    setState(() => _selected.clear());
    _showSnack('${_clipboard.length} élément(s) coupé(s)');
  }

  Future<void> _paste() async {
    if (_clipboard.isEmpty) return;
    final state = context.read<AppState>();
    // Ignore un élément collé sur lui-même ou dans son propre sous-dossier
    final items = _clipboard.where((i) {
      final dest = '$_currentPath/${i.name}';
      return dest != i.fullPath && !'$_currentPath/'.startsWith('${i.fullPath}/');
    }).toList();
    if (items.isEmpty) {
      _showSnack('Rien à coller ici (même dossier)', isError: true);
      return;
    }
    // Éléments du même nom déjà présents ici → confirmation avant de les remplacer
    final existing = _items.map((e) => e.name).toSet();
    final conflicts = items.where((i) => existing.contains(i.name)).map((i) => i.name).toList();
    if (conflicts.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Text('Remplacer ?'),
          content: Text('${conflicts.length} élément(s) existe(nt) déjà ici :\n${conflicts.take(5).join('\n')}${conflicts.length > 5 ? '\n…' : ''}\n\nIls seront remplacés.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(false),
              child: const Text('Annuler'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(true),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
              child: const Text('Remplacer'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _loading = true);
    int success = 0;
    for (final item in items) {
      final dest = '$_currentPath/${item.name}';
      try {
        // Élément existant remplacé : supprimé d'abord (sinon un dossier
        // serait copié DANS le dossier du même nom au lieu de le remplacer)
        final pre = existing.contains(item.name) ? 'rm -rf ${_shq(dest)} && ' : '';
        final op = _clipboardIsCut ? 'mv' : 'cp -r';
        // __OK__ seulement si la commande a réussi (avant : succès compté même en cas d'échec)
        final out = await state.ssh.execute('$pre$op ${_shq(item.fullPath)} ${_shq(dest)} && echo __OK__');
        if (out.contains('__OK__')) success++;
      } catch (_) {}
    }
    if (_clipboardIsCut) _clipboard = [];
    await _loadDir(_currentPath);
    final failed = items.length - success;
    _showSnack(failed == 0 ? '$success élément(s) collé(s)' : '$success collé(s), $failed en échec', isError: failed > 0);
  }

  Future<void> _renameSelected() async {
    if (_selectedItems.length != 1) return;
    final item = _selectedItems.first;
    final ctrl = TextEditingController(text: item.name);
    final newName = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Renommer'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Nouveau nom',
            hintStyle: const TextStyle(color: Colors.white38),
          ),
          onSubmitted: (v) => Navigator.of(ctx, rootNavigator: true).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(null),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(ctrl.text.trim()),
            child: const Text('Renommer'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (newName != null && newName.isNotEmpty && newName != item.name) {
      if (newName.contains('/')) {
        _showSnack('« / » interdit dans un nom', isError: true);
        setState(() => _selected.clear());
        return;
      }
      // Jamais d'écrasement : avant, renommer vers un nom existant le remplaçait
      if (_items.any((i) => i.name == newName)) {
        _showSnack('« $newName » existe déjà ici', isError: true);
        setState(() => _selected.clear());
        return;
      }
      setState(() => _loading = true);
      final state = context.read<AppState>();
      var ok = false;
      try {
        final dest = '$_currentPath/$newName';
        final out = await state.ssh.execute(
            'mv -n ${_shq(item.fullPath)} ${_shq(dest)} && [ ! -e ${_shq(item.fullPath)} ] && echo __OK__');
        ok = out.contains('__OK__');
      } catch (_) {}
      await _loadDir(_currentPath);
      if (!ok) _showSnack('Échec du renommage', isError: true);
    }
    if (mounted) setState(() => _selected.clear());
  }


  /// Liste récursivement tous les fichiers d'un dossier distant, avec leur
  /// taille, en UNE seule commande SSH (une seule aller-retour réseau, même
  /// si le dossier contient beaucoup de sous-dossiers).
  ///
  /// Utilise `find ... -exec stat -c "%s %n" {} \;` plutôt que
  /// `find -printf` : BusyBox (utilisé sur Batocera) ne supporte pas
  /// `-printf` (extension GNU), mais `-exec` + `stat -c` sont déjà utilisés
  /// ailleurs dans l'app et fonctionnent sur les deux.
  ///
  /// La sortie de la commande est encadrée par deux marqueurs uniques : sur
  /// certaines configs, le shell Batocera peut renvoyer sa bannière système
  /// (CPU/RAM/features...) mélangée au stdout de la commande, et chaque
  /// ligne de cette bannière serait sinon prise à tort pour un "fichier" par
  /// le parsing ci-dessous. Ne garder que ce qui est strictement entre les
  /// deux marqueurs élimine ce bruit, peu importe sa source exacte.
  ///
  /// Retourne une liste de (chemin relatif au dossier, taille en octets).
  Future<List<MapEntry<String, int>>> _listFolderRecursive(String folderPath) async {
    final state = context.read<AppState>();
    final marker = 'FOCLABROC_FIND_${DateTime.now().microsecondsSinceEpoch}';
    final cmd = 'echo $marker; '
        'find ${_shq(folderPath)} -type f -exec stat -c "%s %n" {} \\; 2>/dev/null; '
        'echo ${marker}_END';
    final out = await state.ssh.execute(cmd);

    // Isole strictement ce qui se trouve entre les deux marqueurs.
    final startIdx = out.indexOf(marker);
    final endIdx = out.indexOf('${marker}_END');
    if (startIdx < 0 || endIdx < 0 || endIdx <= startIdx) return const [];
    final body = out.substring(startIdx + marker.length, endIdx);

    final prefix = folderPath.endsWith('/') ? folderPath : '$folderPath/';
    final result = <MapEntry<String, int>>[];
    for (final rawLine in body.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final spaceIdx = line.indexOf(' ');
      if (spaceIdx < 0) continue;
      // Garde-fou supplémentaire : une ligne valide commence toujours par un
      // nombre (la taille). Toute ligne qui ne matche pas ce format est
      // ignorée plutôt que de produire un faux "fichier" au nom absurde.
      final size = int.tryParse(line.substring(0, spaceIdx));
      if (size == null) continue;
      final fullPath = line.substring(spaceIdx + 1);
      final rel = fullPath.startsWith(prefix)
          ? fullPath.substring(prefix.length)
          : fullPath.split('/').last;
      if (rel.isNotEmpty) result.add(MapEntry(rel, size));
    }
    return result;
  }

  Future<void> _downloadSelected() async {
    if (_selected.isEmpty) return;
    final state = context.read<AppState>();
    final selectedFiles = _items.where((it) => _selected.contains(it.fullPath) && !it.isDir).toList();
    final selectedFolders = _items.where((it) => _selected.contains(it.fullPath) && it.isDir).toList();
    if (selectedFiles.isEmpty && selectedFolders.isEmpty) {
      _showSnack('Sélectionnez au moins un fichier ou dossier');
      return;
    }

    // File d'attente unifiée : fichiers sélectionnés directement + fichiers
    // trouvés récursivement dans les dossiers sélectionnés. `size` = 0 pour
    // les fichiers directs (récupérée à la volée pendant le download, comme
    // avant) ; déjà connue pour les fichiers de dossier (via le stat groupé).
    final queue = <({String remotePath, String localRelPath, int size})>[];
    for (final f in selectedFiles) {
      queue.add((remotePath: f.fullPath, localRelPath: f.name, size: 0));
    }

    // Dossiers sélectionnés : recensement récursif AVANT de lancer quoi que
    // ce soit, pour pouvoir présenter un récapitulatif et demander
    // confirmation (uniquement dans ce cas — un download de simples fichiers
    // reste immédiat, sans étape supplémentaire, comme avant).
    if (selectedFolders.isNotEmpty) {
      showDialog(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (_) => const Center(child: Card(
          child: Padding(padding: EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(color: Colors.purpleAccent),
              SizedBox(height: 16),
              Text('Analyse du dossier...', style: TextStyle(color: Colors.white70)),
            ]),
          ),
        )),
      );

      for (final folder in selectedFolders) {
        try {
          final entries = await _listFolderRecursive(folder.fullPath);
          for (final e in entries) {
            queue.add((
              remotePath: '${folder.fullPath}/${e.key}',
              localRelPath: '${folder.name}/${e.key}',
              size: e.value,
            ));
          }
        } catch (_) {
          // Un dossier illisible ne bloque pas les autres
        }
      }

      if (mounted) Navigator.of(context, rootNavigator: true).pop(); // ferme "Analyse..."
      if (!mounted) return;

      final folderFilesCount = queue.length - selectedFiles.length;
      final totalBytes = queue.fold<int>(0, (a, e) => a + e.size);
      final proceed = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Row(children: [
            Icon(Icons.folder_zip_rounded, color: Colors.purpleAccent, size: 22),
            SizedBox(width: 8),
            Text('Télécharger le(s) dossier(s) ?', style: TextStyle(fontSize: 15)),
          ]),
          content: Text(
            '${selectedFolders.length} dossier${selectedFolders.length > 1 ? "s" : ""} · '
            '$folderFilesCount fichier${folderFilesCount > 1 ? "s" : ""}'
            '${selectedFiles.isNotEmpty ? " + ${selectedFiles.length} fichier(s) sélectionné(s)" : ""}\n'
            'Taille totale estimée : ${_FileItem._formatSize(totalBytes)}',
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(false),
              child: const Text('Annuler'),
            ),
            ElevatedButton.icon(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(true),
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Télécharger'),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.purpleAccent),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }

    const downloadsPath = '/storage/emulated/0/Download';
    final downloadsDir = Directory(downloadsPath);
    if (!await downloadsDir.exists()) await downloadsDir.create(recursive: true);

    // Note, AVANT de rien télécharger, quels dossiers de premier niveau
    // (un par dossier source sélectionné) n'existent pas encore côté
    // téléphone. Si l'opération est annulée, ceux-là peuvent être supprimés
    // entièrement (recursive) sans risque d'effacer des fichiers déjà
    // présents avant cette opération — filet de sécurité en plus de la
    // suppression fichier par fichier, au cas où celle-ci ne suffise pas
    // (ex. restrictions d'accès selon la version d'Android).
    final freshTopFolders = <String>{};
    for (final folder in selectedFolders) {
      final topDir = Directory('$downloadsPath/${folder.name}');
      if (!await topDir.exists()) freshTopFolders.add(topDir.path);
    }

    // ── Transfert parallèle : plusieurs workers piochent dans la file, chacun
    // avec son propre canal SFTP réutilisé pour tous ses fichiers. Gain net
    // sur beaucoup de petits fichiers ; sur de gros fichiers le réseau est
    // déjà saturé. Limité à 6 : OpenSSH accepte 10 canaux par connexion (MaxSessions),
    // on garde de la marge pour les commandes, le terminal et le tunnel.
    // Pas de verrou : Dart est mono-thread, l'état partagé n'est modifié
    // qu'entre deux `await`.
    // slotName/slotProgress = fichier en cours de chaque worker (dialog).
    // globalProgress = (fichiers terminés + fractions en cours) / total —
    // reste juste même quand la taille d'un fichier n'est pas connue.
    const maxWorkers = 6;
    final workerCount = queue.length < maxWorkers ? queue.length : maxWorkers;
    final slotName = List<String?>.filled(workerCount, null);
    final slotProgress = List<double>.filled(workerCount, 0.0);
    int doneCount = 0;
    double globalProgress = 0.0;
    // Passe à true dès que l'utilisateur confirme l'annulation. Vérifié dans
    // onProgress pour interrompre le transfert en cours au prochain paquet
    // reçu, sans attendre la fin du fichier.
    bool cancelled = false;

    // Référence vers le setState DU DIALOG (pas celui de l'écran principal).
    // Le dialog vit dans une route/overlay séparée : appeler le setState de
    // _FileManagerScreenState ne le rafraîchit PAS, d'où la barre de
    // progression qui restait figée sur "1" pendant tout le téléchargement.
    StateSetter? dialogSetState;

    /// Demande confirmation avant d'annuler (transfert potentiellement long,
    /// mieux vaut éviter un tap accidentel).
    Future<void> requestCancel() async {
      final confirm = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Row(children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orangeAccent, size: 22),
            SizedBox(width: 8),
            Text('Annuler le téléchargement ?', style: TextStyle(fontSize: 15)),
          ]),
          content: const Text(
            'Le transfert en cours sera interrompu et les fichiers déjà '
            'téléchargés lors de cette opération seront supprimés.',
            style: TextStyle(fontSize: 13, color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(false),
              child: const Text('Continuer le téléchargement'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(true),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
              child: const Text('Annuler'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        cancelled = true;
        if (mounted) dialogSetState?.call(() {});
      }
    }

    // Dialog modal avec progression : une barre par fichier en cours +
    // une barre globale sur l'ensemble de la file en dessous.
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          dialogSetState = setDlgState;
          return AlertDialog(
            backgroundColor: AppColors.surface,
            // Largeur fixe : évite que la boîte change de taille pendant le
            // transfert (le nom de fichier ou le texte de % pourrait sinon
            // faire varier la largeur naturelle du contenu).
            content: SizedBox(
              width: 280,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.download_rounded, color: Colors.purpleAccent, size: 32),
                const SizedBox(height: 12),
                Text(
                  cancelled
                      ? 'Annulation en cours...'
                      : (queue.length > 1 ? 'Terminés $doneCount/${queue.length}' : 'Téléchargement...'),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 18,
                  child: Text(
                    slotName.firstWhere((n) => n != null, orElse: () => null) ?? '',
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                // Barre globale : seule barre affichée (plusieurs fichiers
                // transférés en parallèle, pas de barre par fichier).
                ...[
                  const SizedBox(height: 16),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Progression totale',
                      style: TextStyle(color: Colors.white38, fontSize: 11)),
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: globalProgress,
                    color: AppColors.success,
                    backgroundColor: AppColors.success.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                    minHeight: 8,
                  ),
                  const SizedBox(height: 4),
                  Text('${(globalProgress * 100).toInt()}%',
                    style: const TextStyle(color: AppColors.success, fontSize: 11)),
                ],
              ]),
            ),
            actions: [
              TextButton(
                onPressed: cancelled ? null : requestCancel,
                child: Text('Annuler',
                  style: TextStyle(color: cancelled ? Colors.white24 : AppColors.danger)),
              ),
            ],
          );
        },
      ),
    );

    final saved = <String>[];
    final failed = <String>[];
    // Dossiers créés pendant CE téléchargement (nettoyage si annulé) et
    // fichiers en cours d'écriture (partiels à supprimer si annulé — avec
    // plusieurs workers, il peut y en avoir plusieurs à la fois).
    final createdDirs = <String>{};
    final partialFilePaths = <String>{};
    int nextIdx = 0;

    void refreshProgress() {
      final inFlight = slotProgress.fold<double>(0.0, (a, b) => a + b);
      globalProgress = queue.isEmpty
          ? 1.0
          : ((doneCount + inFlight) / queue.length).clamp(0.0, 1.0);
      if (mounted) dialogSetState?.call(() {});
    }

    Future<void> worker(int w) async {
      final sftp = await state.ssh
          .openSftp()
          .then<SftpClient?>((s) => s, onError: (_) => null);
      // Canal refusé (limite serveur) : ce worker s'arrête, les autres se
      // partagent la file.
      if (sftp == null) return;
      try {
        while (!cancelled && nextIdx < queue.length) {
          final idx = nextIdx++;
          final entry = queue[idx];
          slotName[w] = entry.localRelPath;
          slotProgress[w] = 0.0;
          refreshProgress();
          String? destPath;
          try {
            int totalSize = entry.size;
            if (totalSize == 0) {
              // Taille via le canal SFTP du worker : pas de canal SSH en plus
              // (6 workers + 6 commandes stat dépassaient la limite de 10).
              try {
                totalSize = (await sftp.stat(entry.remotePath)).size ?? 0;
              } catch (_) {}
            }
            if (cancelled) break;
            final destFile = File('$downloadsPath/${entry.localRelPath}');
            final destDir = destFile.parent;
            if (!await destDir.exists()) {
              await destDir.create(recursive: true);
            }
            createdDirs.add(destDir.path);
            destPath = destFile.path;
            partialFilePaths.add(destPath);

            await state.ssh.downloadFileToDisk(
              entry.remotePath,
              destPath,
              sftp: sftp,
              onProgress: (bytes) {
                // Vérifié à chaque paquet : interrompt le transfert dès que
                // possible après confirmation d'annulation.
                if (cancelled) throw const _TransferCancelledException();
                slotProgress[w] = totalSize > 0 ? (bytes / totalSize).clamp(0.0, 1.0) : 0.0;
                refreshProgress();
              },
            );
            saved.add(entry.localRelPath);
            partialFilePaths.remove(destPath);
          } on _TransferCancelledException {
            break;
          } catch (e) {
            // Échecs accumulés (un seul résumé à la fin). Le fichier tronqué
            // éventuel est supprimé pour ne pas laisser un faux fichier
            // complet dans Téléchargements.
            failed.add(entry.localRelPath);
            if (destPath != null) {
              partialFilePaths.remove(destPath);
              try { await File(destPath).delete(); } catch (_) {}
            }
          } finally {
            doneCount++;
            slotName[w] = null;
            slotProgress[w] = 0.0;
            refreshProgress();
          }
        }
      } finally {
        sftp.close();
      }
    }

    // On attend l'arrêt de TOUS les workers : en cas d'annulation, le
    // rollback ne démarre qu'une fois chaque transfert réellement stoppé.
    await Future.wait(List.generate(workerCount, worker));
    // Aucun canal SFTP n'a pu s'ouvrir : le reste de la file compte en échec.
    if (!cancelled) {
      for (int i = nextIdx; i < queue.length; i++) {
        failed.add(queue[i].localRelPath);
      }
    }

    // ── Annulation : rollback complet (fichiers déjà téléchargés + fichiers
    // partiels supprimés, sous-dossiers vides créés pendant l'opération
    // nettoyés) ──────────────────────────────────────────────────────────
    if (cancelled) {
      for (final p in partialFilePaths) {
        try { await File(p).delete(); } catch (_) {}
      }
      // Fichiers déjà complétés avec succès pendant cette opération.
      for (final rel in saved) {
        try { await File('$downloadsPath/$rel').delete(); } catch (_) {}
      }
      // Sous-dossiers créés pendant cette opération : suppression best-effort
      // des plus profonds vers les moins profonds, uniquement s'ils sont
      // maintenant vides (Directory.delete() sans recursive échoue sinon,
      // ce qui est le comportement voulu — on ne supprime jamais un dossier
      // qui contiendrait encore quelque chose).
      final sortedDirs = createdDirs.toList()
        ..sort((a, b) => b.length.compareTo(a.length));
      for (final dir in sortedDirs) {
        try { await Directory(dir).delete(); } catch (_) {}
      }
      // Filet de sécurité : si le dossier de premier niveau (un par dossier
      // source sélectionné) N'EXISTAIT PAS avant cette opération, on le
      // supprime entièrement et récursivement, peu importe ce qu'il reste
      // dedans. Ça garantit un nettoyage complet même si la suppression
      // fichier par fichier ci-dessus a échoué pour certains éléments (ex.
      // restriction d'accès selon la version d'Android) — sans risque
      // puisqu'on sait qu'il n'existait pas avant : tout son contenu vient
      // forcément de cette opération.
      for (final topDir in freshTopFolders) {
        try { await Directory(topDir).delete(recursive: true); } catch (_) {}
      }

      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        setState(() { _downloading = null; _downloadProgress = null; _selected.clear(); });
        _showSnack('Téléchargement annulé', isError: true);
      }
      return;
    }

    if (mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      // Vide la sélection : le transfert est terminé, garder les dossiers/
      // fichiers cochés n'a plus de sens (cohérent avec les autres actions
      // — suppression, etc. — qui quittent aussi le mode sélection à la fin).
      setState(() { _downloading = null; _downloadProgress = null; _selected.clear(); });
      final parts = <String>[];
      if (saved.isNotEmpty) {
        parts.add(saved.length == 1
            ? '${saved.first} téléchargé'
            : '${saved.length} fichiers téléchargés');
      }
      if (failed.isNotEmpty) {
        parts.add('${failed.length} échec${failed.length > 1 ? "s" : ""}');
      }
      if (parts.isNotEmpty) {
        _showSnack(
          '${parts.join(' · ')} dans Téléchargements',
          isError: saved.isEmpty && failed.isNotEmpty,
        );
      }
    }
  }

  Future<void> _deleteSelected() async {
    final count = _selectedItems.length;
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Supprimer ?'),
        content: Text('Supprimer $count élément(s) ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (confirmed == true) {
      setState(() => _loading = true);
      final state = context.read<AppState>();
      for (final item in _selectedItems) {
        try { await state.ssh.execute('rm -rf ${_shq(item.fullPath)}'); } catch (_) {}
      }
      await _loadDir(_currentPath);
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(color: Colors.white)),
      backgroundColor: isError ? Colors.redAccent.shade700 : AppColors.surface,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ));
  }

  /// Envoi de fichiers simples (multi-sélection via appui long dans le
  /// picker) : même fenêtre que l'envoi de dossier — transferts parallèles,
  /// barre de progression globale, bouton Annuler avec rollback.
  Future<void> _uploadFile() async {
    final results = await Navigator.of(context, rootNavigator: true).push<List<InAppFilePickerResult>>(
      MaterialPageRoute(
        builder: (_) => const InAppFilePicker(allowMultiple: true),
        fullscreenDialog: true,
      ),
    );
    if (results == null || results.isEmpty || !mounted) return;
    final localFiles = <({String localPath, String relPath, int size})>[];
    for (final r in results) {
      int size = 0;
      try { size = await File(r.localPath).length(); } catch (_) {}
      localFiles.add((localPath: r.localPath, relPath: r.localPath.split('/').last, size: size));
    }
    if (!mounted) return;
    // La connexion SSH a pu tomber pendant la sélection (appli en
    // arrière-plan) : on la vérifie / rétablit avant de lancer.
    await context.read<AppState>().ensureConnected();
    if (!mounted) return;
    await _runUpload(
      localFiles: localFiles,
      totalBytes: localFiles.fold<int>(0, (a, f) => a + f.size),
      remoteBase: _currentPath,
      isFolder: false,
    );
  }

  /// Envoie un dossier complet du téléphone vers Batocera, avec
  /// récapitulatif de confirmation, double barre de progression (fichier +
  /// globale), bouton Annuler et rollback complet en cas d'annulation —
  /// même logique que le téléchargement de dossier (_downloadSelected),
  /// pour le sens inverse.
  Future<void> _uploadFolder() async {
    // 1) Choisit un dossier LOCAL via le mode dédié du picker in-app.
    final folderResult = await Navigator.of(context, rootNavigator: true).push<InAppFolderPickerResult>(
      MaterialPageRoute(
        builder: (_) => const InAppFilePicker(pickFolderMode: true),
        fullscreenDialog: true,
      ),
    );
    if (folderResult == null || !mounted) return;

    // 2) Liste récursivement tous les fichiers LOCAUX du dossier choisi.
    //    Filesystem du téléphone directement via dart:io — pas de SSH ici.
    //    Utilise FileSystemEntity.typeSync (pas `entity is File`) : comme
    //    pour le picker lui-même, `is File`/`is Directory` peut se tromper
    //    sur Android à cause des liens symboliques.
    final localFiles = <({String localPath, String relPath, int size})>[];
    try {
      final localDir = Directory(folderResult.path);
      await for (final entity in localDir.list(recursive: true, followLinks: false)) {
        FileSystemEntityType type;
        try {
          type = FileSystemEntity.typeSync(entity.path, followLinks: true);
        } catch (_) {
          continue;
        }
        if (type != FileSystemEntityType.file) continue;
        final rel = entity.path.substring(folderResult.path.length + 1);
        int size = 0;
        try { size = await File(entity.path).length(); } catch (_) {}
        localFiles.add((localPath: entity.path, relPath: rel, size: size));
      }
    } catch (e) {
      if (mounted) _showSnack('Erreur lecture dossier : $e', isError: true);
      return;
    }
    if (localFiles.isEmpty) {
      if (mounted) _showSnack('Dossier vide');
      return;
    }
    if (!mounted) return;

    // 3) Récapitulatif + confirmation avant de lancer quoi que ce soit.
    final totalBytes = localFiles.fold<int>(0, (a, f) => a + f.size);
    final proceed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Row(children: [
          Icon(Icons.drive_folder_upload_rounded, color: Colors.purpleAccent, size: 22),
          SizedBox(width: 8),
          Text('Envoyer le dossier ?', style: TextStyle(fontSize: 15)),
        ]),
        content: Text(
          '${folderResult.name}\n'
          '${localFiles.length} fichier${localFiles.length > 1 ? "s" : ""} · '
          'Taille totale estimée : ${_FileItem._formatSize(totalBytes)}',
          style: const TextStyle(fontSize: 13, color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(true),
            icon: const Icon(Icons.upload_rounded, size: 16),
            label: const Text('Envoyer'),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.purpleAccent),
          ),
        ],
      ),
    );
    if (proceed != true || !mounted) return;

    await _runUpload(
      localFiles: localFiles,
      totalBytes: totalBytes,
      remoteBase: '$_currentPath/${folderResult.name}',
      isFolder: true,
    );
  }

  /// Moteur d'envoi commun (dossier ou fichiers simples) : dialog de
  /// progression, 6 transferts parallèles, annulation avec rollback.
  /// `isFolder` = false : destination = dossier courant, qui existe déjà →
  /// aucun dossier créé, et donc aucun dossier supprimé en cas d'annulation.
  Future<void> _runUpload({
    required List<({String localPath, String relPath, int size})> localFiles,
    required int totalBytes,
    required String remoteBase,
    required bool isFolder,
  }) async {
    final state = context.read<AppState>();

    // Vérifie AVANT tout envoi si le dossier de destination existe déjà côté
    // Batocera — s'il n'existe pas, on pourra le supprimer entièrement en
    // filet de sécurité en cas d'annulation (comme freshTopFolders pour le
    // download, mais côté distant).
    // Par prudence, considéré comme EXISTANT tant qu'on n'a pas lu une
    // réponse explicite « n'existe pas » : si la vérification échoue (erreur,
    // bannière mélangée à la sortie…), une annulation ne fera jamais
    // `rm -rf` sur un dossier qui contenait peut-être déjà des fichiers.
    bool remoteTopExisted = true;
    if (isFolder) {
      try {
        final checkOut = await state.ssh.execute('[ -d ${_shq(remoteBase)} ] && echo FOC_DIR_YES || echo FOC_DIR_NO');
        remoteTopExisted = !checkOut.contains('FOC_DIR_NO');
      } catch (_) {}
    }
    if (!mounted) return;

    // Variables de progression partagées avec le dialog (voir
    // _downloadSelected pour le détail de chaque rôle).
    // État partagé avec le dialog : un slot par worker (voir
    // _downloadSelected). Progression globale en octets ici, car toutes les
    // tailles locales sont connues.
    const maxWorkers = 6;
    final workerCount = localFiles.length < maxWorkers ? localFiles.length : maxWorkers;
    final slotName = List<String?>.filled(workerCount, null);
    final slotProgress = List<double>.filled(workerCount, 0.0);
    final slotBytes = List<int>.filled(workerCount, 0);
    int doneCount = 0;
    int doneBytes = 0;
    double globalProgress = 0.0;
    bool cancelled = false;
    StateSetter? dialogSetState;

    Future<void> requestCancel() async {
      final confirm = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: const Row(children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orangeAccent, size: 22),
            SizedBox(width: 8),
            Text('Annuler l\'envoi ?', style: TextStyle(fontSize: 15)),
          ]),
          content: const Text(
            'Le transfert en cours sera interrompu et les fichiers déjà '
            'envoyés lors de cette opération seront supprimés sur Batocera.',
            style: TextStyle(fontSize: 13, color: Colors.white70),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(false),
              child: const Text('Continuer l\'envoi'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(true),
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
              child: const Text('Annuler'),
            ),
          ],
        ),
      );
      if (confirm == true) {
        cancelled = true;
        if (mounted) dialogSetState?.call(() {});
      }
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          dialogSetState = setDlgState;
          return AlertDialog(
            backgroundColor: AppColors.surface,
            content: SizedBox(
              width: 280,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(isFolder ? Icons.drive_folder_upload_rounded : Icons.upload_file_rounded,
                  color: Colors.purpleAccent, size: 32),
                const SizedBox(height: 12),
                Text(
                  cancelled
                      ? 'Annulation en cours...'
                      : (localFiles.length > 1 ? 'Terminés $doneCount/${localFiles.length}' : 'Envoi...'),
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 18,
                  child: Text(
                    slotName.firstWhere((n) => n != null, orElse: () => null) ?? '',
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                // Barre globale : seule barre affichée (plusieurs fichiers
                // transférés en parallèle, pas de barre par fichier).
                ...[
                  const SizedBox(height: 16),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Progression totale',
                      style: TextStyle(color: Colors.white38, fontSize: 11)),
                  ),
                  const SizedBox(height: 6),
                  LinearProgressIndicator(
                    value: globalProgress,
                    color: AppColors.success,
                    backgroundColor: AppColors.success.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(4),
                    minHeight: 8,
                  ),
                  const SizedBox(height: 4),
                  Text('${(globalProgress * 100).toInt()}%',
                    style: const TextStyle(color: AppColors.success, fontSize: 11)),
                ],
              ]),
            ),
            actions: [
              TextButton(
                onPressed: cancelled ? null : requestCancel,
                child: Text('Annuler',
                  style: TextStyle(color: cancelled ? Colors.white24 : AppColors.danger)),
              ),
            ],
          );
        },
      ),
    );

    final saved = <String>[]; // chemins relatifs envoyés avec succès
    final failed = <String>[];
    // Fichiers distants en cours d'écriture = fichiers partiels à supprimer
    // en cas d'annulation. Avec plusieurs workers, il peut y en avoir
    // plusieurs à la fois.
    final partialRemotePaths = <String>{};
    String? firstError; // raison du 1er échec, affichée à la fin

    // Création de TOUS les dossiers distants en amont, par lots de 50 dans
    // une seule commande (au lieu d'un `mkdir -p` via bash -l par
    // sous-dossier pendant l'envoi) — évite des dizaines d'allers-retours.
    final createdRemoteDirs = <String>{};
    for (final f in localFiles) {
      final remotePath = '$remoteBase/${f.relPath}';
      final lastSlash = remotePath.lastIndexOf('/');
      createdRemoteDirs.add(lastSlash > 0 ? remotePath.substring(0, lastSlash) : remoteBase);
    }
    // Fichiers simples : destination = dossier courant (existe déjà) →
    // rien à créer, et surtout rien à supprimer en cas d'annulation.
    if (!isFolder) createdRemoteDirs.clear();
    final dirList = createdRemoteDirs.toList();
    for (int i = 0; i < dirList.length; i += 50) {
      final batch = dirList.sublist(i, (i + 50).clamp(0, dirList.length));
      try {
        await state.ssh.execute('mkdir -p ${batch.map(_shq).join(' ')}');
      } catch (_) {}
    }

    // ── Envoi parallèle : plusieurs workers piochent dans une file commune.
    // Chaque worker a son propre canal SFTP, réutilisé pour tous ses
    // fichiers. Gain surtout sensible sur beaucoup de petits fichiers ; sur
    // de gros fichiers le réseau est déjà saturé. Limité à 6 (voir
    // _downloadSelected).
    // Pas de verrou nécessaire : Dart est mono-thread, les compteurs
    // partagés ne sont modifiés qu'entre deux `await`.
    int nextIdx = 0;

    void refreshProgress() {
      final inFlight = slotBytes.fold<int>(0, (a, b) => a + b);
      globalProgress = totalBytes > 0
          ? ((doneBytes + inFlight) / totalBytes).clamp(0.0, 1.0)
          : (doneCount / localFiles.length).clamp(0.0, 1.0);
      if (mounted) dialogSetState?.call(() {});
    }

    Future<void> worker(int w) async {
      final sftp = await state.ssh
          .openSftp()
          .then<SftpClient?>((s) => s, onError: (_) => null);
      // Canal refusé (limite serveur) : ce worker s'arrête, les autres se
      // partagent la file.
      if (sftp == null) return;
      try {
        while (!cancelled && nextIdx < localFiles.length) {
          final idx = nextIdx++;
          final f = localFiles[idx];
          final remotePath = '$remoteBase/${f.relPath}';
          slotName[w] = f.relPath;
          slotProgress[w] = 0.0;
          slotBytes[w] = 0;
          partialRemotePaths.add(remotePath);
          refreshProgress();

          try {
            await state.ssh.uploadFileFromPath(
              f.localPath,
              remotePath,
              sftp: sftp,
              onProgress: (sent, fileTotal) {
                // Vérifié à chaque paquet : interrompt le transfert dès que
                // possible après confirmation d'annulation.
                if (cancelled) throw const _TransferCancelledException();
                slotBytes[w] = sent;
                slotProgress[w] = fileTotal > 0 ? (sent / fileTotal).clamp(0.0, 1.0) : 0.0;
                refreshProgress();
              },
            );
            saved.add(f.relPath);
            partialRemotePaths.remove(remotePath);
          } on _TransferCancelledException {
            break;
          } catch (e) {
            // Échecs accumulés (un seul résumé à la fin).
            failed.add(f.relPath);
            firstError ??= e is FileSystemException && e.osError?.errorCode == 13
                ? 'lecture refusée par Android (activer « Accès à tous les fichiers »)'
                : e.toString();
            partialRemotePaths.remove(remotePath);
          } finally {
            doneCount++;
            doneBytes += f.size;
            slotName[w] = null;
            slotProgress[w] = 0.0;
            slotBytes[w] = 0;
            refreshProgress();
          }
        }
      } finally {
        sftp.close();
      }
    }

    await Future.wait(List.generate(workerCount, worker));

    // Aucun canal SFTP n'a pu s'ouvrir : les fichiers non traités sont
    // comptés en échec.
    if (!cancelled) {
      for (int i = nextIdx; i < localFiles.length; i++) {
        failed.add(localFiles[i].relPath);
      }
    }

    // ── Annulation : rollback complet côté BATOCERA (fichiers déjà envoyés
    // + fichiers partiels supprimés via SSH, dossiers distants vides créés
    // pendant l'opération nettoyés) ─────────────────────────────────────
    if (cancelled) {
      final toDelete = <String>[
        ...partialRemotePaths,
        ...saved.map((rel) => '$remoteBase/$rel'),
      ];
      for (int i = 0; i < toDelete.length; i += 50) {
        final batch = toDelete.sublist(i, (i + 50).clamp(0, toDelete.length));
        try {
          await state.ssh.execute('rm -f ${batch.map(_shq).join(' ')}');
        } catch (_) {}
      }
      // Dossiers distants créés pendant cette opération : suppression
      // best-effort des plus profonds vers les moins profonds — `rmdir`
      // (sans -r) échoue silencieusement si le dossier contient encore
      // quelque chose, ce qui est le comportement voulu.
      final sortedDirs = createdRemoteDirs.toList()
        ..sort((a, b) => b.length.compareTo(a.length));
      for (int i = 0; i < sortedDirs.length; i += 50) {
        final batch = sortedDirs.sublist(i, (i + 50).clamp(0, sortedDirs.length));
        try {
          await state.ssh.execute('rmdir ${batch.map(_shq).join(' ')} 2>/dev/null');
        } catch (_) {}
      }
      // Filet de sécurité : si le dossier de destination top-level
      // N'EXISTAIT PAS avant cette opération, on le supprime entièrement et
      // récursivement côté Batocera, peu importe ce qu'il reste dedans —
      // sans risque puisqu'on sait qu'il n'existait pas avant.
      if (!remoteTopExisted) {
        try { await state.ssh.execute('rm -rf ${_shq(remoteBase)}'); } catch (_) {}
      }

      if (mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        _showSnack('Envoi annulé', isError: true);
      }
      await _loadDir(_currentPath);
      return;
    }

    if (mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      final parts = <String>[];
      if (saved.isNotEmpty) {
        parts.add(saved.length == 1
            ? '${saved.first} envoyé'
            : '${saved.length} fichiers envoyés');
      }
      if (failed.isNotEmpty) {
        parts.add('${failed.length} échec${failed.length > 1 ? "s" : ""}');
        if (firstError != null) parts.add(firstError!);
      }
      if (parts.isNotEmpty) {
        _showSnack(
          '${parts.join(' · ')} vers Batocera',
          isError: saved.isEmpty && failed.isNotEmpty,
        );
      }
    }
    await _loadDir(_currentPath);
  }

  Future<void> _openFile(_FileItem item) async {
    final ext = _ext(item.name);
    final state = context.read<AppState>();
    final dir = await getTemporaryDirectory();
    if (!mounted) return;
    final localFile = File('${dir.path}/${item.name}');

    if (_videoExts.contains(ext)) {
      showDialog(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (_) => const SkeletonLoadingCard(label: 'Chargement…'),
      );
      try {
        // Serveur HTTP temporaire : lecture en streaming, sans téléchargement
        final srv = MediaServer.instance;
        if (srv.ready && MediaServer.servable(item.fullPath)) {
          final controller = VideoPlayerController.networkUrl(srv.fileUrl(item.fullPath));
          try {
            await controller.initialize().timeout(const Duration(seconds: 20));
            if (!mounted) { controller.dispose(); return; }
            Navigator.of(context, rootNavigator: true).pop();
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => _FmVideoPlayer(title: item.name, preloadedController: controller),
            ));
            return;
          } catch (_) {
            controller.dispose();
            if (!mounted) return;
          }
        }
        await state.ssh.downloadFileToDisk(item.fullPath, localFile.path);
        if (!mounted) return;

        final controller = VideoPlayerController.file(localFile);
        await controller.initialize();

        if (!mounted) { controller.dispose(); return; }
        Navigator.of(context, rootNavigator: true).pop();
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => _FmVideoPlayer(filePath: localFile.path, title: item.name, preloadedController: controller),
        ));
      } catch (e) {
        if (mounted) {
          Navigator.of(context, rootNavigator: true).pop();
          _showSnack('Erreur : $e', isError: true);
        }
      }
      return;
    }

    if (_audioExts.contains(ext)) {
      // Lecteur audio in-app : on réutilise VideoPlayerController qui gère
      // aussi les flux audio purs (pas besoin d'une dépendance audioplayers).
      // L'UI dédiée _FmAudioPlayer affiche une grosse icône à la place de
      // la frame vidéo.
      showDialog(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (_) => const Center(child: Card(
          child: Padding(padding: EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.music_note_rounded, color: AppColors.success, size: 32),
              SizedBox(height: 16),
              CircularProgressIndicator(color: AppColors.success),
              SizedBox(height: 12),
              Text('Chargement...', style: TextStyle(fontSize: 12, color: Colors.white70)),
            ]),
          ),
        )),
      );
      try {
        await state.ssh.downloadFileToDisk(item.fullPath, localFile.path);
        if (!mounted) return;

        final controller = VideoPlayerController.file(localFile);
        await controller.initialize();

        if (!mounted) { controller.dispose(); return; }
        Navigator.of(context, rootNavigator: true).pop();
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => _FmAudioPlayer(title: item.name, preloadedController: controller),
        ));
      } catch (e) {
        if (mounted) {
          Navigator.of(context, rootNavigator: true).pop();
          _showSnack('Erreur : $e', isError: true);
        }
      }
      return;
    }

    setState(() => _downloading = item.name);
    try {
      if (_pdfExts.contains(ext)) {
        await state.ssh.downloadFileToDisk(item.fullPath, localFile.path);
      } else {
        final bytes = await state.ssh.downloadFile(item.fullPath);
        await localFile.writeAsBytes(bytes);
      }
      if (!mounted) return;

      if (_imageExts.contains(ext)) {
        final bytes = await localFile.readAsBytes();
        if (!mounted) return;
        Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
          builder: (_) => Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              title: Text(item.name, style: const TextStyle(fontSize: 14)),
            ),
            body: InteractiveViewer(
              minScale: 0.5,
              maxScale: 5.0,
              child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
            ),
          ),
        ));
      } else if (_pdfExts.contains(ext)) {
        Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
          builder: (_) => _FmPdfViewer(filePath: localFile.path, title: item.name),
        ));
      } else {
        await OpenFilex.open(localFile.path);
      }
    } catch (e) {
      _showSnack('Erreur : $e', isError: true);
    } finally {
      if (mounted) setState(() => _downloading = null);
    }
  }

  Future<void> _openEditor(_FileItem item) async {
    setState(() => _loading = true);
    String content;
    try {
      final state = context.read<AppState>();
      content = await state.ssh.readFile(item.fullPath);
    } catch (e) {
      // Lecture ratée : on N'OUVRE PAS l'éditeur (un éditeur vide enregistré
      // aurait effacé le fichier).
      if (mounted) {
        setState(() => _loading = false);
        _showSnack('Lecture impossible : $e', isError: true);
      }
      return;
    }
    if (mounted) setState(() => _loading = false);
    if (!mounted) return;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => _TextEditorScreen(
          filename: item.name,
          fullPath: item.fullPath,
          initialContent: content,
        ),
      ),
    );
  }

  void _showFileOptions(_FileItem item) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              margin: const EdgeInsets.symmetric(vertical: 10),
              width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: [
                  Icon(_iconForFile(item.name), color: _colorForFile(item.name), size: 20),
                  const SizedBox(width: 10),
                  Expanded(child: Text(item.name,
                    style: const TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis)),
                ],
              ),
            ),
            const Divider(color: Colors.white10, height: 1),
            if (_isEditable(item.name))
              ListTile(
                leading: const Icon(Icons.edit_rounded, color: AppColors.warning),
                title: const Text('Modifier', style: TextStyle(color: Colors.white70)),
                subtitle: const Text('Éditeur intégré + sauvegarde sur Batocera',
                    style: TextStyle(color: Colors.white38, fontSize: 11)),
                onTap: () { Navigator.of(ctx, rootNavigator: true).pop(); _openEditor(item); },
              ),
            if (_isOpenable(item.name) && !_isText(item.name))
              ListTile(
                leading: Icon(
                  _isImage(item.name) ? Icons.image_rounded
                      : _isVideo(item.name) ? Icons.play_circle_rounded
                      : _isAudio(item.name) ? Icons.music_note_rounded
                      : Icons.open_in_new_rounded,
                  color: AppColors.success,
                ),
                title: Text(
                  _isImage(item.name) ? 'Voir l\'image'
                      : _isVideo(item.name) ? 'Lire la vidéo'
                      : _isAudio(item.name) ? 'Lire l\'audio'
                      : 'Ouvrir',
                  style: const TextStyle(color: Colors.white70),
                ),
                onTap: () { Navigator.of(ctx, rootNavigator: true).pop(); _openFile(item); },
              ),
            if (_isText(item.name))
              ListTile(
                leading: const Icon(Icons.visibility_rounded, color: Colors.blueAccent),
                title: const Text('Voir le contenu', style: TextStyle(color: Colors.white70)),
                onTap: () { Navigator.of(ctx, rootNavigator: true).pop(); _viewFileInApp(item); },
              ),
            ListTile(
              leading: const Icon(Icons.download_rounded, color: Colors.purpleAccent),
              title: const Text('Télécharger', style: TextStyle(color: Colors.white70)),
              subtitle: const Text('Enregistrer dans Téléchargements',
                  style: TextStyle(color: Colors.white38, fontSize: 11)),
              onTap: () {
                Navigator.of(ctx, rootNavigator: true).pop();
                setState(() { _selected.clear(); _selected.add(item.fullPath); });
                _downloadSelected();
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_rounded, color: AppColors.danger),
              title: const Text('Supprimer', style: TextStyle(color: Colors.white70)),
              onTap: () {
                Navigator.of(ctx, rootNavigator: true).pop();
                setState(() => _selected.add(item.fullPath));
                _deleteSelected();
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _viewFileInApp(_FileItem item) async {
    setState(() => _loading = true);
    String content;
    try {
      final state = context.read<AppState>();
      // Extensions texte connues → lire directement sans check binaire.
      // Le `file` de BusyBox sur Batocera peut mal identifier certains fichiers (ex: .log).
      final knownText = _isText(item.name) || _isEditable(item.name);
      bool isText = knownText;
      if (!knownText) {
        final fileType = await state.ssh.execute('file ${_shq(item.fullPath)} | grep -o text || echo binary');
        isText = fileType.contains('text');
      }
      if (isText) {
        content = await state.ssh.readFile(item.fullPath);
      } else {
        content = '[Fichier binaire — aperçu non disponible]';
      }
    } catch (e) { content = 'Erreur : $e'; }
    finally { if (mounted) setState(() => _loading = false); }
    if (!mounted) return;
    final capturedContent = content;
    showModalBottomSheet(
      context: context, useRootNavigator: true, isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetCtx) => DraggableScrollableSheet(
        initialChildSize: 0.8, maxChildSize: 0.95, minChildSize: 0.4, expand: false,
        builder: (_, scrollCtrl) => Column(
          children: [
            Container(margin: const EdgeInsets.symmetric(vertical: 10), width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Row(
                children: [
                  const Icon(Icons.article_rounded, color: Colors.white38, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(item.name,
                    style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600))),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white38, size: 20),
                    onPressed: () => Navigator.of(sheetCtx, rootNavigator: true).pop()),
                ],
              ),
            ),
            const Divider(color: Colors.white10, height: 1),
            Expanded(child: SingleChildScrollView(
              controller: scrollCtrl, padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).padding.bottom),
              child: SelectableText(capturedContent.isEmpty ? '(fichier vide)' : capturedContent,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.white70, height: 1.6)),
            )),
          ],
        ),
      ),
    );
  }

  IconData _iconForFile(String name) {
    final ext = _ext(name);
    return switch (ext) {
      'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'bmp' => Icons.image_rounded,
      'mp4' || 'mkv' || 'avi' || 'mov' || 'webm' => Icons.movie_rounded,
      'mp3' || 'ogg' || 'wav' || 'flac' => Icons.music_note_rounded,
      'zip' || '7z' || 'tar' || 'gz' => Icons.folder_zip_rounded,
      'cfg' || 'conf' || 'ini' || 'txt' || 'log' => Icons.description_rounded,
      'sh' => Icons.terminal_rounded,
      _ => Icons.insert_drive_file_rounded,
    };
  }

  Color _colorForFile(String name) {
    final ext = _ext(name);
    return switch (ext) {
      'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'bmp' => UiColors.info,
      'mp4' || 'mkv' || 'avi' || 'mov' || 'webm' => Colors.pinkAccent,
      'mp3' || 'ogg' || 'wav' || 'flac' => AppColors.success,
      'zip' || '7z' || 'tar' || 'gz' => UiColors.purple,
      'cfg' || 'conf' || 'ini' || 'txt' || 'log' => AppColors.textSecondary,
      'sh' => Colors.tealAccent,
      _ => AppColors.textMuted,
    };
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final accent = Theme.of(context).colorScheme.primary;
    final selCount = _selected.length;

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(64, 10, 16, 10),
              child: Row(
                children: [
                  if (_selectionMode) ...[
                    GestureDetector(
                      onTap: () => setState(() => _selected.clear()),
                      child: const Icon(Icons.close_rounded, color: Colors.white54),
                    ),
                    const SizedBox(width: 12),
                    Text('$selCount sélectionné(s)',
                        style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: 18)),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.select_all_rounded, color: Colors.white38, size: 20),
                      onPressed: _selectAll,
                      tooltip: 'Tout sélectionner',
                    ),
                  ] else ...[
                    const Text('Fichiers', style: TextStyle(color: AppColors.text, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
                    const Spacer(),
                    if (_loading || _downloading != null || _uploading)
                      _uploading
                        ? SizedBox(
                            width: 160,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    if (_uploadTotalFiles > 1)
                                      Text(
                                        '$_uploadCurrentFile/$_uploadTotalFiles ',
                                        style: TextStyle(color: accent, fontSize: 10),
                                      ),
                                    Flexible(
                                      child: Text(
                                        'Upload: $_uploadingFileName',
                                        style: TextStyle(color: accent, fontSize: 10),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                LinearProgressIndicator(
                                  value: _uploadProgress,
                                  color: accent,
                                  backgroundColor: accent.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                  minHeight: 5,
                                ),
                                Text(
                                  '${(_uploadProgress * 100).toInt()}%',
                                  style: TextStyle(color: accent, fontSize: 10),
                                ),
                              ],
                            ),
                          )
                        : _downloading != null
                          ? SizedBox(
                              width: 160,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Téléch. : $_downloading',
                                    style: const TextStyle(color: Colors.purpleAccent, fontSize: 10),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 3),
                                  LinearProgressIndicator(
                                    value: _downloadProgress,
                                    color: Colors.purpleAccent,
                                    backgroundColor: Colors.purple.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(4),
                                    minHeight: 5,
                                  ),
                                  if (_downloadProgress != null)
                                    Text(
                                      '${(_downloadProgress! * 100).toInt()}%',
                                      style: const TextStyle(color: Colors.purpleAccent, fontSize: 10),
                                    ),
                                ],
                              ),
                            )
                          : Row(children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Text('Chargement...',
                                    style: TextStyle(color: accent, fontSize: 12)),
                              ),
                              SizedBox(width: 18, height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: accent)),
                              const SizedBox(width: 8),
                            ])
                    else ...[
                      HeaderIconButton(
                        icon: Icons.upload_rounded,
                        onTap: state.isConnected ? _uploadFile : null,
                        tooltip: 'Envoyer un fichier',
                      ),
                      const SizedBox(width: 8),
                      HeaderIconButton(
                        icon: Icons.drive_folder_upload_rounded,
                        onTap: state.isConnected ? _uploadFolder : null,
                        tooltip: 'Envoyer un dossier',
                      ),
                      const SizedBox(width: 8),
                      HeaderIconButton(
                        icon: Icons.refresh_rounded,
                        onTap: state.isConnected ? () => _loadDir(_currentPath) : null,
                      ),
                    ],
                  ],
                ],
              ),
            ),

            // Raccourcis vers les dossiers courants
            if (state.isConnected && !_selectionMode)
              SizedBox(
                height: 38,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    for (final s in _shortcuts)
                      Padding(
                        padding: const EdgeInsets.only(right: 6, bottom: 10),
                        child: InfoChip(
                          icon: s.$2,
                          label: s.$1,
                          selected: _currentPath == s.$3,
                          onTap: _currentPath == s.$3 ? null : () => _navigate(s.$3),
                        ),
                      ),
                  ],
                ),
              ),

            // Breadcrumb
            Container(
              height: 40,
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(children: [
                GestureDetector(
                  onTap: _currentPath == '/userdata' ? null : () => _navigate('/userdata'),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
                    child: Icon(Icons.home_rounded, color: accent, size: 18),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.only(right: 12),
                    itemCount: _breadcrumbs.length,
                    itemBuilder: (_, i) {
                      final crumb = _breadcrumbs[i];
                      final label = i == 0 ? 'userdata' : crumb.split('/').last;
                      final isLast = i == _breadcrumbs.length - 1;
                      return Row(children: [
                        if (i > 0)
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 2),
                            child: Icon(Icons.chevron_right_rounded, color: AppColors.textMuted, size: 16),
                          ),
                        GestureDetector(
                          onTap: isLast ? null : () => _navigate(crumb),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                            child: Text(label,
                                style: TextStyle(
                                  color: isLast ? AppColors.text : AppColors.textSecondary,
                                  fontSize: 13,
                                  fontWeight: isLast ? FontWeight.w700 : FontWeight.w400,
                                )),
                          ),
                        ),
                      ]);
                    },
                  ),
                ),
              ]),
            ),

            const SizedBox(height: 8),

            if (_currentPath != '/userdata' && state.isConnected && !_selectionMode)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: InkWell(
                  onTap: _goUp,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: const Row(children: [
                      const Icon(Icons.arrow_upward_rounded, color: Colors.white38, size: 18),
                      SizedBox(width: 10),
                      Text('..', style: TextStyle(color: Colors.white54, fontSize: 14, fontFamily: 'monospace')),
                    ]),
                  ),
                ),
              ),

            const SizedBox(height: 4),

            // Liste
            Expanded(
              child: !state.isConnected
                  ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.wifi_off_rounded, size: 48, color: Colors.white.withValues(alpha: 0.15)),
                      const SizedBox(height: 12),
                      Text('Non connecté', style: Theme.of(context).textTheme.bodyMedium),
                    ]))
                  : _error != null
                      ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 13)),
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            onPressed: () => _loadDir(_currentPath),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Réessayer'),
                          ),
                        ]))
                      : _loading && _items.isEmpty
                          ? Center(child: CircularProgressIndicator(color: accent))
                          : _items.isEmpty
                              ? Center(child: Text('Dossier vide', style: Theme.of(context).textTheme.bodyMedium))
                              : ListView.builder(
                                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 100),
                                  itemCount: _items.length,
                                  itemBuilder: (_, i) {
                                    final item = _items[i];
                                    final isSelected = _selected.contains(item.fullPath);
                                    return _FileListTile(
                                      item: item,
                                      isSelected: isSelected,
                                      selectionMode: _selectionMode,
                                      onTap: () => _onItemTap(item),
                                      onLongPress: () => _onItemLongPress(item),
                                      iconForFile: _iconForFile,
                                      colorForFile: _colorForFile,
                                      isOpenable: _isOpenable(item.name),
                                      isEditable: _isEditable(item.name),
                                      isDownloading: _downloading == item.name,
                                      accent: accent,
                                    );
                                  },
                                ),
            ),
          ],
        ),
      ),

      // Barre d'actions sélection
      bottomSheet: _selectionMode
          ? Container(
              color: AppColors.bg,
              padding: EdgeInsets.fromLTRB(12, 6, 12, 10 + MediaQuery.of(context).padding.bottom),
              child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.surfaceHigh,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.borderStrong),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 24, offset: const Offset(0, -6))],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                    _ActionBtn(
                      icon: Icons.copy_rounded,
                      label: 'Copier',
                      color: Colors.blueAccent,
                      onTap: _copySelected,
                    ),
                    _ActionBtn(
                      icon: Icons.content_cut_rounded,
                      label: 'Couper',
                      color: Colors.orangeAccent,
                      onTap: _cutSelected,
                    ),
                    if (_clipboard.isNotEmpty)
                      _ActionBtn(
                        icon: Icons.content_paste_rounded,
                        label: 'Coller',
                        color: AppColors.success,
                        onTap: _paste,
                      ),
                    if (selCount == 1)
                      _ActionBtn(
                        icon: Icons.drive_file_rename_outline_rounded,
                        label: 'Renommer',
                        color: AppColors.warning,
                        onTap: _renameSelected,
                      ),
                    _ActionBtn(
                      icon: Icons.download_rounded,
                      label: 'Télécharger',
                      color: Colors.purpleAccent,
                      onTap: _downloadSelected,
                    ),
                    _ActionBtn(
                      icon: Icons.delete_rounded,
                      label: 'Supprimer',
                      color: AppColors.danger,
                      onTap: _deleteSelected,
                    ),
                  ],
                ),
              ),
            )
          : _clipboard.isNotEmpty
              ? Container(
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
                  ),
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 8 + MediaQuery.of(context).padding.bottom),
                  child: Row(
                      children: [
                        Icon(_clipboardIsCut ? Icons.content_cut_rounded : Icons.copy_rounded,
                            color: Colors.white38, size: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${_clipboard.length} élément(s) ${_clipboardIsCut ? "coupé(s)" : "copié(s)"}',
                            style: const TextStyle(color: Colors.white54, fontSize: 12),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _paste,
                          icon: const Icon(Icons.content_paste_rounded, size: 16),
                          label: const Text('Coller ici'),
                          style: TextButton.styleFrom(foregroundColor: AppColors.success),
                        ),
                        TextButton(
                          onPressed: () => setState(() => _clipboard.clear()),
                          child: const Text('Annuler', style: TextStyle(color: Colors.white38)),
                        ),
                      ],
                    ),
                )
              : null,
    );
  }
}

class _ActionBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _ActionBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40, height: 40,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

// ─── Éditeur de texte ────────────────────────────────────────────────────────

class _TextEditorScreen extends StatefulWidget {
  final String filename;
  final String fullPath;
  final String initialContent;

  const _TextEditorScreen({
    required this.filename,
    required this.fullPath,
    required this.initialContent,
  });

  @override
  State<_TextEditorScreen> createState() => _TextEditorScreenState();
}

class _TextEditorScreenState extends State<_TextEditorScreen> {
  late TextEditingController _ctrl;
  bool _saving = false;
  bool _modified = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialContent);
    _ctrl.addListener(() {
      if (!_modified && _ctrl.text != widget.initialContent) {
        setState(() => _modified = true);
      }
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final state = context.read<AppState>();
      // Écriture directe via SFTP : avant, le contenu passait par un heredoc
      // shell qui remplaçait les $VAR, EXÉCUTAIT les $(…) et réduisait les \\.
      await state.ssh.writeFileBytes(
        widget.fullPath,
        Uint8List.fromList(utf8.encode(_ctrl.text)),
      );
      setState(() { _modified = false; _saving = false; });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text('Fichier sauvegardé !', style: TextStyle(color: Colors.white)),
          backgroundColor: AppColors.surface,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ));
      }
    } catch (e) {
      setState(() => _saving = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Erreur : $e', style: const TextStyle(color: Colors.white)),
          backgroundColor: Colors.redAccent.shade700,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ));
      }
    }
  }

  Future<bool> _onWillPop() async {
    if (!_modified) return true;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Modifications non sauvegardées'),
        content: const Text('Quitter sans sauvegarder ?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Quitter', style: TextStyle(color: AppColors.danger)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx, false);
              await _save();
              if (mounted) Navigator.maybePop(context);
            },
            child: const Text('Sauvegarder'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return PopScope(
      canPop: !_modified,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) {
          final shouldPop = await _onWillPop();
          if (shouldPop && context.mounted) Navigator.maybePop(context);
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.bgDeep,
        appBar: AppBar(
          backgroundColor: AppColors.appBar,
          elevation: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.filename,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Colors.white)),
              Text(widget.fullPath,
                  style: TextStyle(fontSize: 10, color: Colors.white.withValues(alpha: 0.4)),
                  overflow: TextOverflow.ellipsis),
            ],
          ),
          actions: [
            if (_modified)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text('Modifié', style: TextStyle(color: AppColors.warning, fontSize: 11)),
                  ),
                ),
              ),
            IconButton(
              icon: _saving
                  ? SizedBox(width: 20, height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: accent))
                  : Icon(Icons.save_rounded, color: _modified ? accent : Colors.white38),
              onPressed: _saving || !_modified ? null : _save,
            ),
          ],
        ),
        body: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
          child: TextField(
            controller: _ctrl,
            maxLines: null,
            expands: true,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13, color: Colors.white70, height: 1.6),
            decoration: const InputDecoration(
              border: InputBorder.none,
              contentPadding: EdgeInsets.all(16),
            ),
            keyboardType: TextInputType.multiline,
            autocorrect: false,
            enableSuggestions: false,
          ),
        ),
      ),
    );
  }
}

class _FileListTile extends StatelessWidget {
  final _FileItem item;
  final bool isSelected;
  final bool selectionMode;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final IconData Function(String) iconForFile;
  final Color Function(String) colorForFile;
  final bool isOpenable;
  final bool isEditable;
  final bool isDownloading;
  final Color accent;

  const _FileListTile({
    required this.item,
    required this.isSelected,
    required this.selectionMode,
    required this.onTap,
    required this.onLongPress,
    required this.iconForFile,
    required this.colorForFile,
    required this.isOpenable,
    required this.isEditable,
    required this.isDownloading,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 4),
      decoration: BoxDecoration(
        color: isSelected
            ? accent.withValues(alpha: 0.12)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected ? accent.withValues(alpha: 0.5) : AppColors.border,
          width: 1.5,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: selectionMode
                    ? Container(
                        key: const ValueKey('checkbox'),
                        width: 36, height: 36,
                        decoration: BoxDecoration(
                          color: isSelected ? accent : Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(
                            color: isSelected ? accent : Colors.white24,
                            width: 1.5,
                          ),
                        ),
                        child: isSelected
                            ? const Icon(Icons.check_rounded, color: Colors.white, size: 20)
                            : null,
                      )
                    : Container(
                        key: const ValueKey('icon'),
                        width: 38, height: 38,
                        decoration: BoxDecoration(
                          color: item.isDir
                              ? AppColors.warning.withValues(alpha: 0.16)
                              : colorForFile(item.name).withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: isDownloading
                            ? Padding(
                                padding: const EdgeInsets.all(8),
                                child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                              )
                            : Icon(
                                item.isDir ? Icons.folder_rounded : iconForFile(item.name),
                                color: item.isDir ? AppColors.warning : colorForFile(item.name),
                                size: 20,
                              ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.name,
                        maxLines: 2,
                        style: const TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w600),
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(
                      item.isDir ? 'Dossier • ${item.date}' : '${item.size} • ${item.date}',
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
                    ),
                  ],
                ),
              ),
              if (!selectionMode) ...[
                if (item.isDir)
                  const Icon(Icons.chevron_right_rounded, color: Colors.white24, size: 18)
                else if (isEditable)
                  Icon(Icons.edit_rounded, color: AppColors.warning.withValues(alpha: 0.5), size: 16)
                else if (isOpenable)
                  Icon(Icons.open_in_new_rounded, color: accent.withValues(alpha: 0.5), size: 16),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FileItem {
  final String name;
  final String fullPath;
  final bool isDir;
  final String size;
  final String date;

  const _FileItem({
    required this.name, required this.fullPath,
    required this.isDir, required this.size, required this.date,
  });

  // droits, liens, propriétaire, groupe, taille, date, puis le nom tel quel
  // (avant : découpé sur les espaces puis recollé → « A  B » devenait « A B »)
  static final _lsLine =
      RegExp(r'^(\S+)\s+\S+\s+\S+\s+\S+\s+(\d+)\s+(\d{2}/\d{2}/\d{4}) (.*)$');

  static _FileItem? parse(String line, String parent) {
    try {
      final m = _lsLine.firstMatch(line);
      if (m == null) return null;
      final perms = m.group(1)!;
      // ls -L : un lien est affiché avec le type de sa cible (dossier ou fichier)
      final isDir = perms.startsWith('d');
      final isLink = perms.startsWith('l'); // lien cassé
      final date = m.group(3)!;
      final size = _formatSize(int.tryParse(m.group(2)!) ?? 0);
      final namePart = m.group(4)!;
      final name = isLink && namePart.contains(' -> ') ? namePart.split(' -> ').first : namePart;
      if (name.isEmpty || name == '.' || name == '..') return null;
      return _FileItem(name: name, fullPath: '$parent/$name', isDir: isDir, size: size, date: date);
    } catch (_) { return null; }
  }

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
}

// ─── PDF Viewer ───────────────────────────────────────────────────────────────

class _FmPdfViewer extends StatefulWidget {
  final String filePath;
  final String title;
  const _FmPdfViewer({required this.filePath, required this.title});

  @override
  State<_FmPdfViewer> createState() => _FmPdfViewerState();
}

class _FmPdfViewerState extends State<_FmPdfViewer> {
  int _total = 0;
  int _current = 0;
  bool _ready = false;
  PDFViewController? _ctrl;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.appBar,
        elevation: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
          if (_total > 0) Text('Page ${_current + 1} / $_total', style: const TextStyle(fontSize: 11, color: Colors.white38)),
        ]),
        actions: [
          if (_total > 1) ...[
            IconButton(icon: const Icon(Icons.arrow_back_ios_rounded, size: 18, color: Colors.white54),
                onPressed: _current > 0 ? () => _ctrl?.setPage(_current - 1) : null),
            IconButton(icon: const Icon(Icons.arrow_forward_ios_rounded, size: 18, color: Colors.white54),
                onPressed: _current < _total - 1 ? () => _ctrl?.setPage(_current + 1) : null),
          ],
        ],
      ),
      body: Stack(children: [
        PDFView(
          filePath: widget.filePath,
          enableSwipe: true,
          fitPolicy: FitPolicy.BOTH,
          onRender: (p) => setState(() { _total = p ?? 0; _ready = true; }),
          onPageChanged: (p, t) => setState(() { _current = p ?? 0; _total = t ?? 0; }),
          onViewCreated: (c) => _ctrl = c,
        ),
        if (!_ready) const Center(child: SkeletonDocument(width: 220)),
      ]),
    );
  }
}

// ─── Video Player ─────────────────────────────────────────────────────────────

class _FmVideoPlayer extends StatefulWidget {
  final String? filePath;
  final String? streamUrl;
  final String title;
  final VideoPlayerController? preloadedController;
  const _FmVideoPlayer({this.filePath, this.streamUrl, required this.title, this.preloadedController});
  @override
  State<_FmVideoPlayer> createState() => _FmVideoPlayerState();
}

class _FmVideoPlayerState extends State<_FmVideoPlayer> {
  late VideoPlayerController _controller;
  @override
  void initState() {
    super.initState();
    if (widget.preloadedController != null) {
      _controller = widget.preloadedController!;
      _controller.play();
    } else {
      _controller = (widget.streamUrl != null
          ? VideoPlayerController.networkUrl(Uri.parse(widget.streamUrl!))
          : VideoPlayerController.file(File(widget.filePath!)))
        ..initialize().then((_) {
          if (mounted) { setState(() {}); _controller.play(); }
        });
    }
    _controller.setLooping(false);
    // Listener pour rebuild quand isInitialized change
    _controller.addListener(() { if (mounted) setState(() {}); });
  }

  @override
  void dispose() { _controller.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        title: Text(widget.title, style: const TextStyle(fontSize: 14)),
      ),
      body: _controller.value.isInitialized
          ? SafeArea(
              child: Column(children: [
                Expanded(
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: _controller.value.aspectRatio,
                      child: VideoPlayer(_controller),
                    ),
                  ),
                ),
                VideoProgressIndicator(
                  _controller,
                  allowScrubbing: true,
                  colors: VideoProgressColors(
                    playedColor: accent,
                    bufferedColor: Colors.white24,
                    backgroundColor: Colors.white12,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.replay_10_rounded, color: Colors.white70, size: 28),
                      onPressed: () => _controller.seekTo(_controller.value.position - const Duration(seconds: 10)),
                    ),
                    ValueListenableBuilder(
                      valueListenable: _controller,
                      builder: (_, value, __) => IconButton(
                        iconSize: 44,
                        icon: Icon(value.isPlaying ? Icons.pause_circle_rounded : Icons.play_circle_rounded, color: Colors.white),
                        onPressed: () => value.isPlaying ? _controller.pause() : _controller.play(),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.forward_10_rounded, color: Colors.white70, size: 28),
                      onPressed: () => _controller.seekTo(_controller.value.position + const Duration(seconds: 10)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ]),
            )
          : const Center(child: SkeletonVideo(width: 300)),
    );
  }
}

// ─── Audio Player ─────────────────────────────────────────────────────────────

class _FmAudioPlayer extends StatefulWidget {
  final String title;
  final VideoPlayerController preloadedController;
  const _FmAudioPlayer({required this.title, required this.preloadedController});
  @override
  State<_FmAudioPlayer> createState() => _FmAudioPlayerState();
}

class _FmAudioPlayerState extends State<_FmAudioPlayer> {
  late VideoPlayerController _controller;

  @override
  void initState() {
    super.initState();
    _controller = widget.preloadedController;
    _controller.setLooping(false);
    _controller.play();
    _controller.addListener(() { if (mounted) setState(() {}); });
  }

  @override
  void dispose() { _controller.dispose(); super.dispose(); }

  String _fmtDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final h = d.inHours;
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final value = _controller.value;
    final position = value.position;
    final duration = value.duration;
    final accent = Theme.of(context).colorScheme.primary;
    final progress = duration.inMilliseconds > 0
        ? position.inMilliseconds / duration.inMilliseconds
        : 0.0;

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        backgroundColor: AppColors.appBar,
        elevation: 0,
        title: Text(widget.title,
            style: const TextStyle(fontSize: 14),
            overflow: TextOverflow.ellipsis),
      ),
      body: SafeArea(
        child: Column(children: [
          // Grosse "pochette" centrale (icône note de musique) + nom du fichier
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 200,
                    height: 200,
                    decoration: BoxDecoration(
                      color: AppColors.surface, border: const Border.fromBorderSide(BorderSide(color: AppColors.border)),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.success.withValues(alpha: 0.15),
                          blurRadius: 30,
                          spreadRadius: 4,
                        ),
                      ],
                    ),
                    child: const Icon(
                      Icons.music_note_rounded,
                      color: AppColors.success,
                      size: 100,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      widget.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 2,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Slider de progression interactif
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SliderTheme(
              data: SliderThemeData(
                activeTrackColor: accent,
                inactiveTrackColor: Colors.white12,
                thumbColor: accent,
                overlayColor: accent.withValues(alpha: 0.2),
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                value: progress.clamp(0.0, 1.0),
                onChanged: (v) {
                  if (duration.inMilliseconds > 0) {
                    _controller.seekTo(Duration(
                      milliseconds: (v * duration.inMilliseconds).toInt(),
                    ));
                  }
                },
              ),
            ),
          ),
          // Position / durée totale
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_fmtDuration(position),
                    style: const TextStyle(color: Colors.white60, fontSize: 12)),
                Text(_fmtDuration(duration),
                    style: const TextStyle(color: Colors.white60, fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(height: 8),
          // Contrôles : -10s / play-pause / +10s
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.replay_10_rounded, color: Colors.white70, size: 32),
                onPressed: () {
                  final newPos = position - const Duration(seconds: 10);
                  _controller.seekTo(newPos < Duration.zero ? Duration.zero : newPos);
                },
              ),
              const SizedBox(width: 16),
              IconButton(
                iconSize: 56,
                icon: Icon(
                  value.isPlaying ? Icons.pause_circle_rounded : Icons.play_circle_rounded,
                  color: AppColors.success,
                ),
                onPressed: () =>
                    value.isPlaying ? _controller.pause() : _controller.play(),
              ),
              const SizedBox(width: 16),
              IconButton(
                icon: const Icon(Icons.forward_10_rounded, color: Colors.white70, size: 32),
                onPressed: () {
                  final newPos = position + const Duration(seconds: 10);
                  _controller.seekTo(newPos > duration ? duration : newPos);
                },
              ),
            ],
          ),
          const SizedBox(height: 24),
        ]),
      ),
    );
  }
}
