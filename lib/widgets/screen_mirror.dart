import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/app_state.dart';
import '../models/ui_state.dart';
import '../theme/app_theme.dart';

/// Miroir de l'écran de Batocera : captures successives (quelques images par
/// seconde, en basse définition) envoyées par une seule session SSH.
///
/// Sur Batocera, un petit script Python capture l'écran avec l'outil du
/// système d'affichage (grim sous Wayland, ffmpeg x11grab sous Xorg, fbdump
/// sinon), sans le flash de batocera-screenshot, et écrit chaque image JPEG
/// précédée de sa taille sur la sortie standard. Fermer la session l'arrête.
const _mirrorScript = r'''
import os, sys, struct, time, shutil, subprocess
fps = max(0.5, min(float(sys.argv[1]), 10.0))
width = int(sys.argv[2])
env = '. /etc/profile.d/xdg.sh 2>/dev/null; . /etc/profile.d/wayland.sh 2>/dev/null; '
def run(c, timeout=5):
    try:
        return subprocess.run(c, shell=True, capture_output=True, timeout=timeout).stdout
    except Exception:
        return b''
jpeg = 'ffmpeg -loglevel error -f image2pipe -c:v ppm -i - -vf scale=%d:-2 -q:v 7 -frames:v 1 -f image2 -vcodec mjpeg -' % width
if shutil.which('grim'):
    out = run(env + 'batocera-resolution currentOutput').decode().strip()
    cmd = env + 'grim %s -t ppm - | %s' % (('-o "%s"' % out) if out else '', jpeg)
elif os.path.exists('/usr/bin/getLocalXDisplay') or shutil.which('getLocalXDisplay'):
    cmd = ('export DISPLAY=$(getLocalXDisplay); ffmpeg -loglevel error -f x11grab -i "$DISPLAY" '
           '-vframes 1 -vf scale=%d:-2 -q:v 7 -f image2 -vcodec mjpeg -' % width)
elif shutil.which('fbdump'):
    cmd = 'fbdump 2>/dev/null | ' + jpeg
else:
    sys.stderr.write('no capture tool\n'); sys.exit(1)
o = sys.stdout.buffer
while True:
    t = time.time()
    img = run(cmd)
    if len(img) > 100:
        o.write(struct.pack('>I', len(img)) + img)
        o.flush()
    time.sleep(max(0.0, 1.0 / fps - (time.time() - t)))
''';

class ScreenMirror extends StatefulWidget {
  /// Index de l'onglet qui contient le miroir : il s'arrête quand on en sort
  final int? tabIndex;
  const ScreenMirror({super.key, this.tabIndex});

  @override
  State<ScreenMirror> createState() => _ScreenMirrorState();
}

class _ScreenMirrorState extends State<ScreenMirror> {
  Uint8List? _frame;
  bool _running = false;
  bool _starting = false;
  String? _error;
  int _fps = 3;
  bool _hd = false;
  dynamic _session; // SSHSession
  StreamSubscription<Uint8List>? _sub;
  final BytesBuilder _buf = BytesBuilder(copy: false);
  int _frames = 0;
  DateTime _since = DateTime.now();
  double _realFps = 0;

  @override
  void initState() {
    super.initState();
    currentTabIndex.addListener(_onTab);
  }

  // Onglet quitté : on coupe le flux (inutile d'envoyer des images à un écran caché)
  void _onTab() {
    if (widget.tabIndex != null && currentTabIndex.value != widget.tabIndex && _running) _stop();
  }

  @override
  void dispose() {
    currentTabIndex.removeListener(_onTab);
    _stop();
    super.dispose();
  }

  Future<void> _start() async {
    final state = context.read<AppState>();
    final client = state.ssh.client;
    if (client == null || !state.isConnected) {
      setState(() => _error = 'Non connecté');
      return;
    }
    setState(() { _starting = true; _error = null; });
    try {
      final b64 = base64.encode(utf8.encode(_mirrorScript));
      final session = await client.execute(
          'echo $b64 | base64 -d > /tmp/.foclabroc_mirror.py && '
          'exec python3 -u /tmp/.foclabroc_mirror.py $_fps ${_hd ? 960 : 640}');
      _session = session;
      _buf.clear();
      _frames = 0;
      _since = DateTime.now();
      _sub = session.stdout.listen(_onData, onDone: () {
        if (mounted && _running) setState(() { _running = false; _error ??= 'Miroir interrompu (connexion ou capture).'; });
      });
      session.stderr.listen((d) {
        final msg = utf8.decode(d, allowMalformed: true).trim();
        if (msg.contains('no capture tool') && mounted) {
          setState(() => _error = 'Aucun outil de capture d\'écran trouvé sur Batocera.');
        }
      });
      setState(() { _running = true; _starting = false; });
    } catch (e) {
      setState(() { _starting = false; _error = '$e'; });
    }
  }

  void _onData(Uint8List data) {
    _buf.add(data);
    var bytes = _buf.takeBytes();
    var offset = 0;
    Uint8List? last;
    while (bytes.length - offset >= 4) {
      final len = (bytes[offset] << 24) | (bytes[offset + 1] << 16) | (bytes[offset + 2] << 8) | bytes[offset + 3];
      if (len <= 0 || len > 8 * 1024 * 1024) { offset = bytes.length; break; } // flux désynchronisé
      if (bytes.length - offset - 4 < len) break;
      last = Uint8List.sublistView(bytes, offset + 4, offset + 4 + len);
      offset += 4 + len;
      _frames++;
    }
    if (offset < bytes.length) _buf.add(Uint8List.sublistView(bytes, offset));
    if (last != null && mounted) {
      final secs = DateTime.now().difference(_since).inMilliseconds / 1000;
      setState(() {
        _frame = Uint8List.fromList(last!);
        if (secs > 2) { _realFps = _frames / secs; _frames = 0; _since = DateTime.now(); }
      });
    }
  }

  void _stop() {
    _sub?.cancel();
    _sub = null;
    try { _session?.close(); } catch (_) {}
    _session = null;
    if (mounted) setState(() => _running = false);
  }

  Future<void> _restart() async {
    _stop();
    await Future.delayed(const Duration(milliseconds: 200));
    if (mounted) _start();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Column(children: [
      // Barre : lecture / arrêt, images par seconde, qualité
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        child: Row(children: [
          IconButton.filledTonal(
            onPressed: _starting ? null : (_running ? _stop : _start),
            icon: Icon(_running ? Icons.stop_rounded : Icons.play_arrow_rounded),
            tooltip: _running ? 'Arrêter' : 'Démarrer',
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _running
                  ? 'En direct · ${_realFps.toStringAsFixed(1)} img/s'
                  : (_starting ? 'Démarrage…' : 'Miroir de l\'écran arrêté'),
              style: TextStyle(color: _running ? AppColors.success : AppColors.textMuted, fontSize: 12),
            ),
          ),
          PopupMenuButton<String>(
            tooltip: 'Réglages',
            icon: const Icon(Icons.tune_rounded, color: AppColors.textMuted, size: 20),
            onSelected: (v) {
              setState(() {
                if (v == 'hd') {
                  _hd = !_hd;
                } else {
                  _fps = int.parse(v);
                }
              });
              if (_running) _restart();
            },
            itemBuilder: (_) => [
              for (final f in const [1, 2, 3, 5, 8])
                CheckedPopupMenuItem(value: '$f', checked: _fps == f, child: Text('$f img/s')),
              const PopupMenuDivider(),
              CheckedPopupMenuItem(value: 'hd', checked: _hd, child: const Text('Meilleure qualité')),
            ],
          ),
        ]),
      ),
      Expanded(
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          decoration: BoxDecoration(
            color: Colors.black,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: _running ? accent.withValues(alpha: 0.5) : AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          alignment: Alignment.center,
          child: _error != null
              ? Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(_error!, textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                )
              : _frame != null
                  ? InteractiveViewer(
                      maxScale: 4,
                      child: Image.memory(_frame!, gaplessPlayback: true, fit: BoxFit.contain),
                    )
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.connected_tv_rounded, size: 40, color: Colors.white.withValues(alpha: 0.2)),
                      const SizedBox(height: 10),
                      Text(_starting ? 'Démarrage…' : 'Touche le bouton lecture pour voir l\'écran de Batocera\n(quelques images par seconde)',
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
                    ]),
        ),
      ),
    ]);
  }
}
