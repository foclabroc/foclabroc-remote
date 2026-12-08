import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/ui_kit.dart';

/// Galerie des captures d'écran de Batocera (/userdata/screenshots).
///
/// - Liste en UNE commande (script Python côté Batocera), tri du plus récent
///   au plus ancien.
/// - Miniatures générées côté Batocera (PIL, sinon ffmpeg) puis téléchargées :
///   quelques Ko au lieu de plusieurs Mo par capture. Si aucune des deux
///   méthodes ne marche, l'image complète est téléchargée.
/// - Cache local (dossier temporaire du téléphone) des miniatures et des
///   images complètes, indexé par chemin + date + taille.
/// - Visionneuse plein écran : balayage gauche/droite, zoom au doigt,
///   partage (galerie, messagerie…) et suppression sur Batocera.

const _screenshotsDir = '/userdata/screenshots';
const _remoteThumbDir = '/tmp/foc_shot_thumbs';

const _listScript = r'''
import os, json
d = '/userdata/screenshots'
out = []
exts = ('.png', '.jpg', '.jpeg', '.webp', '.bmp')
if os.path.isdir(d):
    for root, dirs, files in os.walk(d):
        dirs[:] = [x for x in dirs if not x.startswith('.')]
        for f in files:
            if f.startswith('.') or not f.lower().endswith(exts):
                continue
            p = os.path.join(root, f)
            try:
                st = os.stat(p)
            except Exception:
                continue
            if st.st_size <= 0:
                continue
            out.append({'path': p, 'name': f, 'size': st.st_size, 'mtime': int(st.st_mtime)})
out.sort(key=lambda x: x['mtime'], reverse=True)
print('FOC_SHOTS_JSON' + json.dumps(out))
''';

const _thumbScript = r'''
import os, sys, subprocess
src, dst = sys.argv[1], sys.argv[2]
ok = os.path.exists(dst) and os.path.getsize(dst) > 0
if not ok:
    try:
        os.makedirs(os.path.dirname(dst), exist_ok=True)
    except Exception:
        pass
    try:
        from PIL import Image
        im = Image.open(src)
        im.thumbnail((480, 480))
        im.convert('RGB').save(dst, 'JPEG', quality=80)
        ok = True
    except Exception:
        ok = False
    if not ok:
        try:
            subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-i', src,
                            '-vf', 'scale=480:-2', '-q:v', '5', dst],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=20)
            ok = os.path.exists(dst) and os.path.getsize(dst) > 0
        except Exception:
            ok = False
print('FOC_THUMB_OK' if ok else 'FOC_THUMB_FAIL')
''';

String _shellQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";

class _Shot {
  final String path;
  final String name;
  final int size;
  final int mtime;
  const _Shot({required this.path, required this.name, required this.size, required this.mtime});

  /// Clé de cache : change si le fichier est remplacé.
  String get key => md5.convert(utf8.encode('$path|$mtime|$size')).toString();

  String get ext {
    final i = name.lastIndexOf('.');
    return i >= 0 ? name.substring(i + 1).toLowerCase() : 'png';
  }

  String get dateLabel {
    final d = DateTime.fromMillisecondsSinceEpoch(mtime * 1000);
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  String get sizeLabel {
    if (size >= 1024 * 1024) return '${(size / (1024 * 1024)).toStringAsFixed(1)} Mo';
    if (size >= 1024) return '${(size / 1024).toStringAsFixed(0)} Ko';
    return '$size o';
  }
}

/// Aperçu des 3 dernières captures (onglet Capture).
class RecentScreenshotsStrip extends StatefulWidget {
  final VoidCallback onOpenGallery;
  final int refreshToken; // change → recharge
  const RecentScreenshotsStrip({super.key, required this.onOpenGallery, this.refreshToken = 0});

  @override
  State<RecentScreenshotsStrip> createState() => _RecentScreenshotsStripState();
}

class _RecentScreenshotsStripState extends State<RecentScreenshotsStrip> {
  List<_Shot> _shots = [];
  int _total = 0;
  bool _loading = true;
  final Map<String, Uint8List> _thumbs = {};
  bool _started = false;

  @override
  void didUpdateWidget(covariant RecentScreenshotsStrip old) {
    super.didUpdateWidget(old);
    if (_started && old.refreshToken != widget.refreshToken) _load();
  }

  Future<String> _exec(String cmd) async {
    try {
      final session = await context.read<AppState>().ssh.client!.execute('$cmd 2>/dev/null');
      final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await session.done;
      return utf8.decode(bytes, allowMalformed: true).trim();
    } catch (_) {
      return '';
    }
  }

  Future<String> _py(String script, [List<String> args = const []]) {
    final b64 = base64Encode(utf8.encode(script));
    return _exec("echo '$b64' | base64 -d | python3 - ${args.map(_shellQuote).join(' ')}");
  }

  Future<void> _load() async {
    if (!mounted || !context.read<AppState>().isConnected) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    final out = await _py(_listScript);
    if (!mounted) return;
    final i = out.indexOf('FOC_SHOTS_JSON');
    var shots = <_Shot>[];
    try {
      if (i >= 0) {
        final list = jsonDecode(out.substring(i + 'FOC_SHOTS_JSON'.length).trim()) as List;
        shots = list.map((e) {
          final m = e as Map<String, dynamic>;
          return _Shot(path: m['path'].toString(), name: m['name'].toString(),
              size: (m['size'] as num).toInt(), mtime: (m['mtime'] as num).toInt());
        }).toList();
      }
    } catch (_) {}
    setState(() {
      _total = shots.length;
      _shots = shots.take(3).toList();
      _loading = false;
    });
    for (final s in _shots) {
      if (_thumbs.containsKey(s.key)) continue;
      final b = await _thumb(s);
      if (!mounted) return;
      if (b != null) setState(() => _thumbs[s.key] = b);
    }
  }

  Future<Uint8List?> _thumb(_Shot shot) async {
    try {
      final tmp = await getTemporaryDirectory();
      final dir = Directory('${tmp.path}/foc_screenshots');
      if (!await dir.exists()) await dir.create(recursive: true);
      final local = File('${dir.path}/thumb_${shot.key}.jpg');
      if (await local.exists() && await local.length() > 0) return await local.readAsBytes();
      if (!mounted) return null;
      final ssh = context.read<AppState>().ssh;
      final remote = '$_remoteThumbDir/${shot.key}.jpg';
      final res = await _py(_thumbScript, [shot.path, remote]);
      final bytes = await ssh.downloadFile(res.contains('FOC_THUMB_OK') ? remote : shot.path);
      if (bytes.isNotEmpty) await local.writeAsBytes(bytes);
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Widget _cell(int i, {int flex = 1}) {
    final shot = i < _shots.length ? _shots[i] : null;
    final bytes = shot == null ? null : _thumbs[shot.key];
    final more = i == 2 && _total > 3;
    return Expanded(
      flex: flex,
      child: Padding(
        padding: EdgeInsets.only(left: i == 0 ? 0 : 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(fit: StackFit.expand, children: [
            Container(color: AppColors.surfaceHigh),
            if (bytes != null) Image.memory(bytes, fit: BoxFit.cover, cacheWidth: 480, gaplessPlayback: true),
            if (more)
              Container(
                color: Colors.black.withValues(alpha: 0.55),
                alignment: Alignment.center,
                child: Text('+ ${_total - 2}',
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800)),
              ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Premier chargement quand l'onglet devient visible
    if (!_started && TickerMode.of(context)) {
      _started = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
    if (!_loading && _total == 0) {
      return const SizedBox(
        height: 40,
        child: Center(
          child: Text('Aucune capture pour le moment',
              style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
        ),
      );
    }
    return GestureDetector(
      onTap: widget.onOpenGallery,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        height: 74,
        child: Row(children: [_cell(0, flex: 2), _cell(1), _cell(2)]),
      ),
    );
  }
}

class ScreenshotGalleryScreen extends StatefulWidget {
  const ScreenshotGalleryScreen({super.key});

  @override
  State<ScreenshotGalleryScreen> createState() => _ScreenshotGalleryScreenState();
}

class _ScreenshotGalleryScreenState extends State<ScreenshotGalleryScreen> {
  List<_Shot> _shots = [];
  bool _loading = true;
  String? _error;

  // Miniatures : cache mémoire + file d'attente (3 téléchargements à la fois)
  final Map<String, Uint8List> _thumbs = {};
  final Set<String> _thumbFailed = {};
  final Set<String> _thumbQueued = {};
  final List<_Shot> _thumbQueue = [];
  int _thumbWorkers = 0;
  static const _maxThumbWorkers = 3;
  int _generation = 0; // invalide la file après un rechargement

  Directory? _cacheDir;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<Directory> _getCacheDir() async {
    if (_cacheDir != null) return _cacheDir!;
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/foc_screenshots');
    if (!await dir.exists()) await dir.create(recursive: true);
    _cacheDir = dir;
    return dir;
  }

  Future<String> _execDirect(String cmd) async {
    try {
      final state = context.read<AppState>();
      // 2>/dev/null bloque la bannière Batocera qui pollue stdout
      final session = await state.ssh.client!.execute('$cmd 2>/dev/null');
      final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await session.done;
      return utf8.decode(bytes, allowMalformed: true).trim();
    } catch (_) {
      return '';
    }
  }

  Future<String> _runPython(String script, [List<String> args = const []]) {
    final b64 = base64Encode(utf8.encode(script));
    final a = args.map(_shellQuote).join(' ');
    return _execDirect("echo '$b64' | base64 -d | python3 - $a");
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    if (!state.isConnected) {
      setState(() { _loading = false; _error = 'Non connecté'; });
      return;
    }
    setState(() { _loading = true; _error = null; });
    _generation++;
    _thumbQueue.clear();
    _thumbQueued.clear();
    _thumbFailed.clear();
    final out = await _runPython(_listScript);
    if (!mounted) return;
    final i = out.indexOf('FOC_SHOTS_JSON');
    if (i < 0) {
      setState(() { _loading = false; _error = 'Impossible de lire $_screenshotsDir'; });
      return;
    }
    try {
      final list = jsonDecode(out.substring(i + 'FOC_SHOTS_JSON'.length).trim()) as List;
      final shots = list.map((e) {
        final m = e as Map<String, dynamic>;
        return _Shot(
          path: m['path'].toString(),
          name: m['name'].toString(),
          size: (m['size'] as num).toInt(),
          mtime: (m['mtime'] as num).toInt(),
        );
      }).toList();
      setState(() { _shots = shots; _loading = false; });
    } catch (e) {
      setState(() { _loading = false; _error = 'Erreur : $e'; });
    }
  }

  // ─── Miniatures ─────────────────────────────────────────────────────────────

  void _requestThumb(_Shot shot) {
    if (_thumbs.containsKey(shot.key) || _thumbFailed.contains(shot.key) ||
        _thumbQueued.contains(shot.key)) {
      return;
    }
    _thumbQueued.add(shot.key);
    _thumbQueue.add(shot);
    _pumpThumbs();
  }

  void _pumpThumbs() {
    while (_thumbWorkers < _maxThumbWorkers && _thumbQueue.isNotEmpty) {
      // Les plus récemment demandées d'abord (= celles visibles à l'écran)
      final shot = _thumbQueue.removeLast();
      _thumbWorkers++;
      final gen = _generation;
      _loadThumb(shot).whenComplete(() {
        _thumbWorkers--;
        if (mounted && gen == _generation) _pumpThumbs();
      });
    }
  }

  Future<void> _loadThumb(_Shot shot) async {
    try {
      final dir = await _getCacheDir();
      final local = File('${dir.path}/thumb_${shot.key}.jpg');
      Uint8List? bytes;
      if (await local.exists() && await local.length() > 0) {
        bytes = await local.readAsBytes();
      } else {
        if (!mounted) return;
        final state = context.read<AppState>();
        final remote = '$_remoteThumbDir/${shot.key}.jpg';
        final res = await _runPython(_thumbScript, [shot.path, remote]);
        if (res.contains('FOC_THUMB_OK')) {
          bytes = await state.ssh.downloadFile(remote);
        } else {
          // Ni PIL ni ffmpeg : on prend l'image complète
          bytes = await _fullImage(shot);
        }
        if (bytes != null && bytes.isNotEmpty) await local.writeAsBytes(bytes);
      }
      if (!mounted) return;
      setState(() {
        if (bytes != null && bytes.isNotEmpty) {
          _thumbs[shot.key] = bytes;
        } else {
          _thumbFailed.add(shot.key);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _thumbFailed.add(shot.key));
    } finally {
      _thumbQueued.remove(shot.key);
    }
  }

  /// Image complète (cache local d'abord).
  Future<Uint8List?> _fullImage(_Shot shot) async {
    try {
      final file = await _fullImageFile(shot);
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<File> _fullImageFile(_Shot shot) async {
    final dir = await _getCacheDir();
    final local = File('${dir.path}/full_${shot.key}.${shot.ext}');
    if (await local.exists() && await local.length() == shot.size) return local;
    if (!mounted) throw Exception('Écran fermé');
    final state = context.read<AppState>();
    final bytes = await state.ssh.downloadFile(shot.path);
    await local.writeAsBytes(bytes);
    return local;
  }

  // ─── Actions ────────────────────────────────────────────────────────────────

  Future<void> _share(_Shot shot) async {
    try {
      final file = await _fullImageFile(shot);
      // Copie sous le vrai nom du fichier (plus parlant dans l'appli cible)
      final dir = await _getCacheDir();
      final named = await file.copy('${dir.path}/${shot.name}');
      await Share.shareXFiles([XFile(named.path)]);
    } catch (e) {
      _showSnack('Erreur : $e', isError: true);
    }
  }

  Future<bool> _delete(_Shot shot) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer la capture ?'),
        content: Text('${shot.name}\n\nElle sera supprimée de Batocera.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer', style: TextStyle(color: AppColors.danger)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    await _execDirect('rm -f -- ${_shellQuote(shot.path)} ${_shellQuote('$_remoteThumbDir/${shot.key}.jpg')}');
    final check = await _execDirect('[ -e ${_shellQuote(shot.path)} ] && echo EXISTS || echo GONE');
    if (!mounted) return false;
    if (check.contains('EXISTS')) {
      _showSnack('Suppression impossible', isError: true);
      return false;
    }
    try {
      final dir = await _getCacheDir();
      for (final f in [
        File('${dir.path}/thumb_${shot.key}.jpg'),
        File('${dir.path}/full_${shot.key}.${shot.ext}'),
      ]) {
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
    setState(() {
      _shots.removeWhere((s) => s.path == shot.path);
      _thumbs.remove(shot.key);
    });
    _showSnack('Capture supprimée');
    return true;
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg, style: const TextStyle(color: Colors.white)),
      backgroundColor: isError ? AppColors.danger.withValues(alpha: 0.85) : AppColors.surfaceHigh,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ));
  }

  void _openViewer(int index) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => _ShotViewer(
        shots: List<_Shot>.from(_shots),
        initialIndex: index,
        thumbs: _thumbs,
        loadFull: _fullImage,
        onShare: _share,
        onDelete: _delete,
      ),
    ));
  }

  // ─── UI ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Scaffold(
      appBar: AppBar(
        title: Text(_shots.isEmpty || _loading
            ? 'Screenshots'
            : 'Screenshots (${_shots.length})'),
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _loading
          ? const SkeletonGrid(crossAxisCount: 2, childAspectRatio: 1.25, count: 8, padding: EdgeInsets.fromLTRB(12, 12, 12, 24))
          : _error != null
              ? Center(child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.error_outline_rounded, color: AppColors.textMuted, size: 40),
                    const SizedBox(height: 12),
                    Text(_error!, textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Réessayer'),
                    ),
                  ]),
                ))
              : _shots.isEmpty
                  ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.photo_library_outlined, color: AppColors.textMuted, size: 48),
                      const SizedBox(height: 12),
                      Text('Aucune capture dans $_screenshotsDir',
                          style: Theme.of(context).textTheme.bodyMedium),
                    ]))
                  : RefreshIndicator(
                      color: accent,
                      onRefresh: _load,
                      child: GridView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          childAspectRatio: 1.25,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                        ),
                        itemCount: _shots.length,
                        itemBuilder: (_, i) {
                          final shot = _shots[i];
                          final thumb = _thumbs[shot.key];
                          if (thumb == null) _requestThumb(shot);
                          return _ShotTile(
                            shot: shot,
                            thumb: thumb,
                            failed: _thumbFailed.contains(shot.key),
                            accent: accent,
                            onTap: () => _openViewer(i),
                          );
                        },
                      ),
                    ),
    );
  }
}

class _ShotTile extends StatelessWidget {
  final _Shot shot;
  final Uint8List? thumb;
  final bool failed;
  final Color accent;
  final VoidCallback onTap;

  const _ShotTile({
    required this.shot,
    required this.thumb,
    required this.failed,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Container(
              color: Colors.black,
              child: thumb != null
                  ? Image.memory(thumb!, fit: BoxFit.cover, cacheWidth: 480, gaplessPlayback: true)
                  : Center(
                      child: failed
                          ? const Icon(Icons.broken_image_outlined, color: AppColors.textMuted)
                          : SizedBox(width: 18, height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: accent)),
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            child: Text(shot.dateLabel,
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 11),
                overflow: TextOverflow.ellipsis),
          ),
        ]),
      ),
    );
  }
}

// ─── Visionneuse plein écran ──────────────────────────────────────────────────

class _ShotViewer extends StatefulWidget {
  final List<_Shot> shots;
  final int initialIndex;
  final Map<String, Uint8List> thumbs;
  final Future<Uint8List?> Function(_Shot) loadFull;
  final Future<void> Function(_Shot) onShare;
  final Future<bool> Function(_Shot) onDelete;

  const _ShotViewer({
    required this.shots,
    required this.initialIndex,
    required this.thumbs,
    required this.loadFull,
    required this.onShare,
    required this.onDelete,
  });

  @override
  State<_ShotViewer> createState() => _ShotViewerState();
}

class _ShotViewerState extends State<_ShotViewer> {
  late final PageController _pageCtrl;
  late int _index;
  bool _zoomed = false;
  bool _sharing = false;
  final Map<String, Uint8List> _full = {};
  final Set<String> _loadingFull = {};

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _pageCtrl = PageController(initialPage: _index);
    _ensureFull(_index);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    super.dispose();
  }

  void _ensureFull(int i) {
    if (i < 0 || i >= widget.shots.length) return;
    final shot = widget.shots[i];
    if (_full.containsKey(shot.key) || _loadingFull.contains(shot.key)) return;
    _loadingFull.add(shot.key);
    widget.loadFull(shot).then((bytes) {
      _loadingFull.remove(shot.key);
      if (mounted && bytes != null) setState(() => _full[shot.key] = bytes);
    });
  }

  Future<void> _deleteCurrent() async {
    if (widget.shots.isEmpty) return;
    final shot = widget.shots[_index];
    final ok = await widget.onDelete(shot);
    if (!ok || !mounted) return;
    setState(() {
      widget.shots.removeAt(_index);
      _full.remove(shot.key);
      if (_index >= widget.shots.length) _index = widget.shots.length - 1;
    });
    if (widget.shots.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    _ensureFull(_index);
  }

  Future<void> _shareCurrent() async {
    if (_sharing || widget.shots.isEmpty) return;
    setState(() => _sharing = true);
    await widget.onShare(widget.shots[_index]);
    if (mounted) setState(() => _sharing = false);
  }

  @override
  Widget build(BuildContext context) {
    final shot = widget.shots.isEmpty ? null : widget.shots[_index];
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: shot == null
            ? const SizedBox.shrink()
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(shot.name, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                Text('${shot.dateLabel}  ·  ${shot.sizeLabel}  ·  ${_index + 1}/${widget.shots.length}',
                    style: const TextStyle(fontSize: 10, color: AppColors.textSecondary)),
              ]),
        actions: [
          IconButton(
            tooltip: 'Partager / enregistrer',
            icon: _sharing
                ? const SizedBox(width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.share_rounded),
            onPressed: _sharing ? null : _shareCurrent,
          ),
          IconButton(
            tooltip: 'Supprimer',
            icon: const Icon(Icons.delete_outline_rounded, color: AppColors.danger),
            onPressed: _deleteCurrent,
          ),
        ],
      ),
      body: PageView.builder(
        controller: _pageCtrl,
        physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
        itemCount: widget.shots.length,
        onPageChanged: (i) {
          setState(() { _index = i; _zoomed = false; });
          _ensureFull(i);
          _ensureFull(i + 1);
        },
        itemBuilder: (_, i) {
          final s = widget.shots[i];
          final bytes = _full[s.key] ?? widget.thumbs[s.key];
          final loading = !_full.containsKey(s.key);
          return _ZoomableImage(
            key: ValueKey(s.key),
            bytes: bytes,
            loading: loading,
            onZoomChanged: (z) { if (z != _zoomed) setState(() => _zoomed = z); },
          );
        },
      ),
    );
  }
}

class _ZoomableImage extends StatefulWidget {
  final Uint8List? bytes;
  final bool loading;
  final ValueChanged<bool> onZoomChanged;

  const _ZoomableImage({super.key, required this.bytes, required this.loading, required this.onZoomChanged});

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage> {
  final TransformationController _ctrl = TransformationController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(children: [
      Positioned.fill(
        child: widget.bytes == null
            ? const SizedBox.shrink()
            : InteractiveViewer(
                transformationController: _ctrl,
                minScale: 1.0,
                maxScale: 6.0,
                onInteractionEnd: (_) =>
                    widget.onZoomChanged(_ctrl.value.getMaxScaleOnAxis() > 1.01),
                child: Center(
                  child: Image.memory(widget.bytes!, fit: BoxFit.contain, gaplessPlayback: true),
                ),
              ),
      ),
      if (widget.loading)
        const Positioned(
          top: 12, right: 12,
          child: SizedBox(width: 18, height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70)),
        ),
    ]);
  }
}
