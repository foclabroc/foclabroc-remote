import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'ssh_service.dart';
import '../utils/image_cache_dir.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Mise en cache de tous les médias « légers » de la bibliothèque
// (screenshot = image, boîtier = thumbnail, logo = wheel sinon marquee),
// pour qu'ils restent visibles hors ligne. Pas de vidéos, maps ni manuels.
//
// Les fichiers vont dans le même cache que la Bibliothèque
// (<stockage interne>/batocera_img_cache/<md5 de la route API>), avec un fichier .mtime :
// la fiche d'un jeu les retrouve donc directement, en ligne comme hors ligne.
// Aucun texte ici : identique en FR et en EN.
// ═══════════════════════════════════════════════════════════════════════════

// Compression « équilibrée » (côté Batocera, avec ffmpeg) : image ramenée à
// 1080 px maximum, JPEG qualité ~80 ; PNG gardé (redimensionné) s'il a de la
// transparence (logos, boîtiers 3D). On garde l'original si ça ne gagne rien.
const _compressPy = r'''
import subprocess, shutil
FF = shutil.which('ffmpeg')
VF = "scale='min(1080,iw)':'min(1080,ih)':force_original_aspect_ratio=decrease,scale=trunc(iw/2)*2:trunc(ih/2)*2"
def compress(data):
    if not FF or len(data) < 2048:
        return data
    if data[:1] == b'<' or (data[:4] == b'RIFF' and data[8:12] == b'WEBP'):
        return data
    alpha = False
    if data[:8] == b'\x89PNG\r\n\x1a\n' and len(data) > 26:
        ct = data[25]
        alpha = ct in (4, 6) or (ct == 3 and b'tRNS' in data[:8192])
    if alpha:
        enc = ['-c:v', 'png', '-pred', 'mixed']
    else:
        enc = ['-c:v', 'mjpeg', '-q:v', '4', '-pix_fmt', 'yuvj420p']
    try:
        p = subprocess.run([FF, '-v', 'error', '-threads', '1', '-i', 'pipe:0', '-vf', VF, '-frames:v', '1'] + enc +
                           ['-f', 'image2pipe', 'pipe:1'],
                           input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=40)
        out = p.stdout
        if p.returncode == 0 and len(out) > 100 and len(out) < len(data) * 0.9:
            return out
    except Exception:
        pass
    return data
''';

/// Récupère une image de l'API ES, compressée (pour l'affichage en ligne).
const _fetchPy = r'''
import sys, urllib.request
''' + _compressPy + r'''
try:
    with urllib.request.urlopen('http://127.0.0.1:1234' + sys.argv[1], timeout=8) as r:
        d = r.read()
    sys.stdout.buffer.write(compress(d) if len(d) > 100 else d)
except Exception:
    pass
''';

const _script = r'''
import sys, os, json, hashlib, urllib.request, urllib.error, urllib.parse, random
from concurrent.futures import ThreadPoolExecutor
from collections import deque
from email.utils import parsedate_to_datetime
''' + _compressPy + r'''
mode = sys.argv[1]
HIDDEN = {'all', 'recordings', 'imageviewer', 'favorites', 'recent', 'flatpak', 'odcommander'}
def get(p):
    with urllib.request.urlopen('http://127.0.0.1:1234' + p, timeout=30) as r:
        return json.loads(r.read().decode('utf-8', 'replace'))
systems = [s for s in get('/systems')
           if s.get('visible') == 'true' and s.get('name') not in HIDDEN
           and s.get('collection') not in ('true', True)]

if mode == 'size':
    import xml.etree.ElementTree as ET
    seen = set(); total = 0
    for s in systems:
        n = s['name']
        for gl in ('/userdata/roms/%s/gamelist.xml' % n,
                   '/userdata/system/configs/emulationstation/gamelists/%s/gamelist.xml' % n):
            if not os.path.isfile(gl):
                continue
            base = '/userdata/roms/%s' % n
            try:
                root = ET.parse(gl).getroot()
            except Exception:
                continue
            for g in root.iter('game'):
                if (g.findtext('hidden') or '').strip() == 'true':
                    continue
                for p in (g.findtext('image'), g.findtext('thumbnail'), g.findtext('wheel') or g.findtext('marquee')):
                    if not p or not p.strip():
                        continue
                    p = p.strip()
                    fp = p if p.startswith('/') else os.path.normpath(os.path.join(base, p))
                    if fp in seen:
                        continue
                    try:
                        total += os.path.getsize(fp)
                        seen.add(fp)
                    except Exception:
                        pass
            break
    # Estimation compressée : on compresse un échantillon et on applique le ratio
    est = total
    if FF and seen:
        sample = random.sample(sorted(seen), min(40, len(seen)))
        a = b = 0
        for fp in sample:
            try:
                d = open(fp, 'rb').read()
            except Exception:
                continue
            a += len(d)
            b += len(compress(d))
        if a > 0:
            est = int(total * b / a)
    print('FOCSIZE %d %d %d' % (len(seen), total, est))
    sys.exit(0)

squeeze = len(sys.argv) > 3 and sys.argv[3] == 'c'

cached = set()
try:
    cached = set(open(sys.argv[2]).read().split())
except Exception:
    pass
jobs = []
for s in systems:
    try:
        games = get('/systems/%s/games' % urllib.parse.quote(s['name']))
    except Exception:
        continue
    for g in games:
        if g.get('hidden') == 'true':
            continue
        for r in (g.get('image'), g.get('thumbnail'), g.get('wheel') or g.get('marquee')):
            if not r:
                continue
            k = hashlib.md5(r.encode('utf-8')).hexdigest()
            if k in cached:
                continue
            cached.add(k)
            jobs.append((r, k))
out = sys.stdout.buffer
out.write(('FOCTOTAL %d\n' % len(jobs)).encode()); out.flush()
def fetch(r):
    with urllib.request.urlopen('http://127.0.0.1:1234' + r, timeout=20) as resp:
        data = resp.read()
        lm = resp.headers.get('Last-Modified')
    mt = 1
    if lm:
        try:
            mt = int(parsedate_to_datetime(lm).timestamp())
        except Exception:
            pass
    return mt, data
# EmulationStation ne supporte pas bien les requêtes simultanées : téléchargements
# UN PAR UN ; seule la compression (ffmpeg) tourne en parallèle.
workers = max(2, min(4, os.cpu_count() or 2))
pool = ThreadPoolExecutor(workers) if squeeze else None
q = deque()
fails = 0
def emit(item):
    k, mt, data, fut = item
    if data is None:
        out.write(('FOCSKIP %s\n' % k).encode())
    else:
        if fut is not None:
            try:
                data = fut.result()
            except Exception:
                pass
        out.write(('FOCM %s %d %d\n' % (k, mt, len(data))).encode())
        out.write(data)
    out.flush()
for r, k in jobs:
    data = None; mt = 0
    try:
        mt, data = fetch(r)
        fails = 0
        if len(data) <= 100:
            data = None
    except urllib.error.HTTPError:
        fails = 0  # ES a répondu (média absent) : pas un blocage
    except Exception:
        fails += 1
    if fails >= 8:
        # Batocera / EmulationStation ne répond plus : on arrête proprement
        while q:
            emit(q.popleft())
        out.write(b'FOCERR\n'); out.flush()
        sys.exit(0)
    fut = pool.submit(compress, data) if (pool and data is not None) else None
    q.append((k, mt, data, fut))
    while q and (len(q) > workers * 2 or q[0][3] is None or q[0][3].done()):
        emit(q.popleft())
while q:
    emit(q.popleft())
out.write(b'FOCEND\n'); out.flush()
''';

class PrecacheProgress {
  final int done;
  final int total;
  final int bytes;
  const PrecacheProgress(this.done, this.total, this.bytes);
}

class MediaPrecache {
  MediaPrecache(this.ssh);
  final SshService ssh;
  bool _cancelled = false;
  /// Arrêt parce que Batocera / EmulationStation ne répondait plus.
  bool stalled = false;
  dynamic _session;

  static Future<Directory> cacheFolder() async {
    return imageCacheDir();
  }

  // ── Réglage « médias compressés » (mise en cache ET affichage en ligne) ──
  static const _prefCompress = 'media_compress';
  static bool? _compress;

  static Future<bool> compressEnabled() async {
    if (_compress != null) return _compress!;
    final prefs = await SharedPreferences.getInstance();
    return _compress = prefs.getBool(_prefCompress) ?? false;
  }

  static Future<void> setCompress(bool on) async {
    _compress = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefCompress, on);
  }

  // Liste des images du cache déjà compressées (une clé par ligne)
  static Future<File> _indexFile() async => File('${(await cacheFolder()).path}/compressed.idx');

  static Future<Set<String>> _loadIndex() async {
    try {
      final f = await _indexFile();
      if (await f.exists()) {
        return (await f.readAsString()).split('\n').where((l) => l.length == 32).toSet();
      }
    } catch (_) {}
    return <String>{};
  }

  static Future<void> markCompressed(Iterable<String> keys) async {
    if (keys.isEmpty) return;
    try {
      await (await _indexFile()).writeAsString('${keys.join('\n')}\n', mode: FileMode.append);
    } catch (_) {}
  }

  static Future<void> _unmarkCompressed(Set<String> keys) async {
    if (keys.isEmpty) return;
    try {
      final idx = await _loadIndex();
      idx.removeAll(keys);
      await (await _indexFile()).writeAsString(idx.isEmpty ? '' : '${idx.join('\n')}\n');
    } catch (_) {}
  }

  /// Commande SSH qui renvoie une image de l'API ES déjà compressée.
  static String compressedFetchCommand(String route) {
    final b64 = base64Encode(utf8.encode(_fetchPy));
    final r = route.replaceAll("'", "'\\''");
    return "[ -f /tmp/foc_imgc1.py ] || echo '$b64' | base64 -d > /tmp/foc_imgc1.py; "
        "python3 /tmp/foc_imgc1.py '$r' 2>/dev/null";
  }

  /// Taille actuelle du cache d'images sur le téléphone (octets).
  static Future<int> localCacheSize() async {
    try {
      final dir = await cacheFolder();
      var total = 0;
      await for (final e in dir.list()) {
        if (e is File) total += await e.length();
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> _installScript() async {
    final b64 = base64Encode(utf8.encode(_script));
    await _exec("echo '$b64' | base64 -d > /tmp/foc_precache.py");
  }

  Future<String> _exec(String cmd) async {
    final session = await ssh.client!.execute(cmd);
    final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
    await session.done;
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// Poids des médias de la bibliothèque sur Batocera :
  /// (fichiers, octets d'origine, octets estimés une fois compressés).
  Future<(int, int, int)?> measure() async {
    try {
      await _installScript();
      final out = await _exec('python3 /tmp/foc_precache.py size 2>/dev/null');
      final m = RegExp(r'FOCSIZE (\d+) (\d+) (\d+)').firstMatch(out);
      if (m == null) return null;
      return (int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
    } catch (_) {
      return null;
    }
  }

  void Function()? _cancelWorker;

  void cancel() {
    _cancelled = true;
    _cancelWorker?.call();
    try {
      _session?.close();
    } catch (_) {}
  }

  /// Télécharge les médias absents du cache. Renvoie le nombre de fichiers ajoutés.
  /// [compress] : images compressées ; celles déjà en cache mais pas encore
  /// compressées sont alors retéléchargées (et remplacées) en version légère.
  ///
  /// Le transfert tourne dans un isolate, sur une 2e connexion SSH : le
  /// déchiffrement SSH (en Dart) de centaines de Mo bloquait sinon l'interface
  /// (appli figée, bouton Annuler inutilisable, puis plantage).
  Future<int> run(void Function(PrecacheProgress) onProgress, {bool compress = false}) async {
    final folder = await cacheFolder();
    // Clés déjà en cache → Batocera ne les renvoie pas
    final existing = <String>{};
    await for (final e in folder.list()) {
      final name = e.uri.pathSegments.isNotEmpty ? e.uri.pathSegments.last : '';
      if (e is File && name.length == 32 && !name.contains('.')) existing.add(name);
    }
    final index = await _loadIndex();
    final keys = compress ? existing.intersection(index) : existing;
    await _installScript();
    await ssh.writeFileBytes('/tmp/foc_cached_keys.txt', Uint8List.fromList(utf8.encode(keys.join('\n'))));
    if (_cancelled) return 0;

    final c = ssh.credentials;
    final fromWorker = ReceivePort();
    final done = Completer<Map>();
    SendPort? toWorker;
    fromWorker.listen((msg) {
      if (msg is SendPort) {
        toWorker = msg;
        if (_cancelled) msg.send('cancel');
      } else if (msg is List && msg.length == 3) {
        onProgress(PrecacheProgress(msg[0] as int, msg[1] as int, msg[2] as int));
      } else if (msg is Map && !done.isCompleted) {
        done.complete(msg);
      } else if ((msg == null || (msg is List && msg.length == 2)) && !done.isCompleted) {
        done.complete(const {}); // isolate terminé / planté sans résultat
      }
    });
    _cancelWorker = () => toWorker?.send('cancel');
    Isolate? iso;
    Map result = const {};
    try {
      iso = await Isolate.spawn(_precacheWorker, <String, Object>{
        'port': fromWorker.sendPort,
        'host': c.host,
        'sshPort': c.port,
        'user': c.user,
        'pass': c.pass,
        'folder': folder.path,
        'cmd': 'python3 /tmp/foc_precache.py run /tmp/foc_cached_keys.txt${compress ? ' c' : ''} 2>/dev/null',
      }, onExit: fromWorker.sendPort, onError: fromWorker.sendPort);
      // onExit / onError arrivent comme null / List : on attend le résultat (Map)
      result = await done.future.timeout(const Duration(hours: 6), onTimeout: () => const {});
    } catch (_) {
    } finally {
      _cancelWorker = null;
      fromWorker.close();
      iso?.kill(priority: Isolate.beforeNextEvent);
      _exec('rm -f /tmp/foc_precache.py /tmp/foc_cached_keys.txt').ignore();
    }
    stalled = result['stalled'] == true;
    final written = ((result['written'] as List?) ?? const []).cast<String>().toSet();
    if (compress) {
      await markCompressed(written.difference(index));
    } else {
      await _unmarkCompressed(written.intersection(index));
    }
    return (result['added'] as int?) ?? 0;
  }
}

// ─── Transfert dans un isolate (2e connexion SSH, interface libre) ──────────

Future<void> _precacheWorker(Map<String, Object> a) async {
  final port = a['port'] as SendPort;
  final cmdPort = ReceivePort();
  port.send(cmdPort.sendPort);
  var cancelled = false;
  SSHClient? client;
  SSHSession? session;
  cmdPort.listen((m) {
    if (m == 'cancel') {
      cancelled = true;
      try {
        session?.close();
      } catch (_) {}
    }
  });

  final folder = a['folder'] as String;
  final written = <String>[];
  var total = 0, done = 0, added = 0, bytes = 0;
  var stalled = false;
  var lastSent = DateTime.fromMillisecondsSinceEpoch(0);
  void progress({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(lastSent).inMilliseconds < 150) return;
    lastSent = now;
    port.send([done, total, bytes]);
  }

  try {
    final socket = await SSHSocket.connect(a['host'] as String, a['sshPort'] as int,
        timeout: const Duration(seconds: 8));
    client = SSHClient(
      socket,
      username: a['user'] as String,
      onPasswordRequest: () => a['pass'] as String,
      algorithms: const SSHAlgorithms(
        kex: [SSHKexType.x25519],
        cipher: [SSHCipherType.aes128ctr, SSHCipherType.aes256ctr],
        mac: [SSHMacType.hmacSha1, SSHMacType.hmacSha256],
      ),
    );
    await client.authenticated;
    if (cancelled) throw 'cancel';
    session = await client.execute(a['cmd'] as String);

    var data = Uint8List(0);
    var off = 0;
    (String, int, int)? pending; // clé, mtime, taille
    BytesBuilder? body;
    var finished = false;

    // Le flux SSH n'est jamais mis en pause (bug de fenêtre dartssh2 : blocage
    // à ~2 Mo) : les morceaux passent par une file locale.
    final inbox = StreamController<Uint8List>();
    final sub = session.stdout.listen(inbox.add,
        onError: (_) => inbox.close(), onDone: () => inbox.close(), cancelOnError: true);
    try {
      await for (final chunk in inbox.stream) {
        if (cancelled) break;
        if (off >= data.length) {
          data = chunk;
        } else {
          final rest = data.length - off;
          data = Uint8List(rest + chunk.length)
            ..setRange(0, rest, data, off)
            ..setRange(rest, rest + chunk.length, chunk);
        }
        off = 0;
        while (true) {
          if (pending == null) {
            final nl = data.indexOf(10, off);
            if (nl < 0) break;
            final line = ascii.decode(data.sublist(off, nl), allowInvalid: true).trim();
            off = nl + 1;
            final parts = line.split(' ');
            if (parts.first == 'FOCTOTAL' && parts.length > 1) {
              total = int.tryParse(parts[1]) ?? 0;
              progress(force: true);
            } else if (parts.first == 'FOCSKIP') {
              done++;
              progress();
            } else if (parts.first == 'FOCM' && parts.length >= 4) {
              pending = (parts[1], int.tryParse(parts[2]) ?? 1, int.tryParse(parts[3]) ?? 0);
              body = BytesBuilder();
            } else if (parts.first == 'FOCEND') {
              finished = true;
              break;
            } else if (parts.first == 'FOCERR') {
              stalled = true;
              finished = true;
              break;
            }
          } else {
            final p = pending;
            final need = p.$3 - body!.length;
            final avail = data.length - off;
            if (avail <= 0) break;
            final take = avail < need ? avail : need;
            body.add(Uint8List.sublistView(data, off, off + take));
            off += take;
            if (body.length < p.$3) break;
            final bytesOut = body.takeBytes();
            body = null;
            pending = null;
            try {
              File('$folder/${p.$1}').writeAsBytesSync(bytesOut);
              File('$folder/${p.$1}.mtime').writeAsStringSync('${p.$2 > 0 ? p.$2 : 1}');
              added++;
              bytes += p.$3;
              written.add(p.$1);
            } catch (_) {}
            done++;
            progress();
          }
        }
        if (finished) break;
      }
    } finally {
      try {
        await sub.cancel();
      } catch (_) {}
    }
  } catch (_) {
  } finally {
    try {
      session?.close();
    } catch (_) {}
    try {
      client?.close();
    } catch (_) {}
    progress(force: true);
    port.send(<String, Object>{'added': added, 'stalled': stalled, 'written': written});
    cmdPort.close();
  }
}
