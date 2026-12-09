import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show ValueNotifier;
import 'ssh_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Serveur HTTP temporaire sur Batocera (lecture seule) pour les transferts.
//
// SSH reste utilisé pour les commandes ; les FICHIERS (images, vidéos, PDF,
// captures, téléchargements) passent par ce petit serveur lancé via SSH :
// le réseau natif d'Android est bien plus rapide que le déchiffrement SSH
// fait en Dart, et les vidéos peuvent être lues en streaming.
//
// - Jeton aléatoire à chaque démarrage (toutes les URL commencent par /<jeton>/)
// - Lecture seule, limité à /userdata et /usr/share/emulationstation
// - S'arrête à la déconnexion, ou tout seul après 30 min sans requête
// - Indisponible (pare-feu, python absent…) → l'appli repasse par SSH
// Aucun texte affiché ici : identique en FR et en EN.
// ═══════════════════════════════════════════════════════════════════════════

const _serverPy = r'''
# Serveur HTTP temporaire de Foclabroc Remote (lecture seule).
# Lancé par l'appli via SSH ; s'arrête seul après 30 min sans requête.
# Toutes les URL commencent par /<jeton>/ : sans le jeton, rien n'est servi.
import sys, os, json, hashlib, threading, time, mimetypes, urllib.request, urllib.error, urllib.parse, shutil, subprocess
import xml.etree.ElementTree as ET
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from concurrent.futures import ThreadPoolExecutor
from collections import deque
from email.utils import formatdate, parsedate_to_datetime

TOKEN = sys.argv[1]
PORT_FILE = '/tmp/foc_http.port'
PID_FILE = '/tmp/foc_http.pid'
ROOTS = ('/userdata/', '/usr/share/emulationstation/')
CACHE = '/userdata/system/.cache/foclabroc-remote/img'
HIDDEN = {'all', 'recordings', 'imageviewer', 'favorites', 'recent', 'flatpak', 'odcommander'}
ES_LOCK = threading.BoundedSemaphore(3)   # EmulationStation : 3 requêtes à la fois au plus
last_hit = [time.time()]
FF = shutil.which('ffmpeg')
NICE = shutil.which('nice')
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
    enc = ['-c:v', 'png', '-pred', 'mixed'] if alpha else ['-c:v', 'mjpeg', '-q:v', '4', '-pix_fmt', 'yuvj420p']
    try:
        # Priorité basse : Batocera (jeux, EmulationStation, SSH) reste réactif
        pre = [NICE, '-n', '19'] if NICE else []
        p = subprocess.run(pre + [FF, '-v', 'error', '-threads', '1', '-i', 'pipe:0', '-vf', VF, '-frames:v', '1'] + enc +
                           ['-f', 'image2pipe', 'pipe:1'],
                           input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=40)
        out = p.stdout
        if p.returncode == 0 and len(out) > 100 and len(out) < len(data) * 0.9:
            return out
    except Exception:
        pass
    return data

def compressed_file(fp):
    """Version compressée d'un fichier image, gardée sur Batocera (calculée une fois)."""
    st = os.stat(fp)
    key = hashlib.md5(('%s|%d|%d' % (fp, int(st.st_mtime), st.st_size)).encode('utf-8', 'replace')).hexdigest()
    cp = os.path.join(CACHE, key)
    try:
        with open(cp, 'rb') as f:
            return f.read()
    except Exception:
        pass
    with open(fp, 'rb') as f:
        data = f.read()
    out = compress(data)
    try:
        os.makedirs(CACHE, exist_ok=True)
        tmp = cp + '.tmp%d' % threading.get_ident()
        with open(tmp, 'wb') as f:
            f.write(out)
        os.replace(tmp, cp)
    except Exception:
        pass
    return out

def es_get(route, timeout=15):
    with ES_LOCK:
        with urllib.request.urlopen('http://127.0.0.1:1234' + route, timeout=timeout) as r:
            return r.read(), r.headers.get('Last-Modified'), r.headers.get('Content-Type')

def es_head(route):
    # GET dont on ne lit que les en-têtes (EmulationStation ne gère pas
    # forcément HEAD) ; la connexion est fermée sans lire le contenu
    with ES_LOCK:
        with urllib.request.urlopen('http://127.0.0.1:1234' + route, timeout=5) as r:
            return r.headers.get('Last-Modified')

def es_json(route):
    return json.loads(es_get(route, 30)[0].decode('utf-8', 'replace'))

def allowed(fp):
    rp = os.path.realpath(fp)
    return any(rp.startswith(r) for r in ROOTS) and os.path.isfile(rp), rp

# ── gamelist : rom → fichiers médias (cache par mtime du gamelist) ──
_gl_cache = {}
_gl_lock = threading.Lock()
def gamelist_for(system):
    for gl in ('/userdata/roms/%s/gamelist.xml' % system,
               '/userdata/system/configs/emulationstation/gamelists/%s/gamelist.xml' % system):
        try:
            mt = os.path.getmtime(gl)
        except Exception:
            continue
        with _gl_lock:
            c = _gl_cache.get(gl)
            if c and c[0] == mt:
                return c[1]
        base = '/userdata/roms/%s' % system
        res = {}
        try:
            root = ET.parse(gl).getroot()
        except Exception:
            return {}
        def absp(p):
            p = (p or '').strip()
            if not p:
                return None
            if p.startswith('~/'):
                p = '/userdata/system/' + p[2:]
            return os.path.normpath(p if p.startswith('/') else os.path.join(base, p))
        for g in root.iter('game'):
            rom = absp(g.findtext('path'))
            if not rom:
                continue
            res[rom] = {t: absp(g.findtext(t)) for t in
                        ('image', 'thumbnail', 'wheel', 'marquee', 'video', 'manual', 'map', 'titleshot', 'fanart', 'bezel', 'boxback')}
        with _gl_lock:
            _gl_cache[gl] = (mt, res)
        return res
    return {}

def media_file(rom, tag):
    rom = os.path.normpath(rom)
    parts = rom.split('/')
    if len(parts) < 4 or parts[1] != 'userdata' or parts[2] != 'roms':
        return None
    m = gamelist_for(parts[3]).get(rom) or {}
    fp = m.get(tag)
    return fp if fp and os.path.isfile(fp) else None

class H(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def log_message(self, *a):
        pass

    def _send(self, code, body=b'', ctype='application/octet-stream', extra=None):
        self.send_response(code)
        self.send_header('Content-Type', ctype)
        self.send_header('Content-Length', str(len(body)))
        for k, v in (extra or {}).items():
            self.send_header(k, v)
        self.end_headers()
        if self.command != 'HEAD':
            self.wfile.write(body)

    def _file(self, fp, squeeze=False):
        st = os.stat(fp)
        lm = formatdate(st.st_mtime, usegmt=True)
        ctype = mimetypes.guess_type(fp)[0] or 'application/octet-stream'
        if squeeze and ctype.startswith('image/'):
            body = compressed_file(fp)
            return self._send(200, body, 'image/jpeg' if body[:2] == b'\xff\xd8' else ctype, {'Last-Modified': lm})
        size = st.st_size
        start, end = 0, size - 1
        rng = self.headers.get('Range')
        code = 200
        if rng and rng.startswith('bytes='):
            try:
                a, b = rng[6:].split(',')[0].split('-')
                if a:
                    start = int(a); end = int(b) if b else size - 1
                else:
                    start = size - int(b)
                start = max(0, start); end = min(end, size - 1)
                code = 206
            except Exception:
                start, end, code = 0, size - 1, 200
        length = max(0, end - start + 1)
        self.send_response(code)
        self.send_header('Content-Type', ctype)
        self.send_header('Accept-Ranges', 'bytes')
        self.send_header('Last-Modified', lm)
        self.send_header('Content-Length', str(length))
        if code == 206:
            self.send_header('Content-Range', 'bytes %d-%d/%d' % (start, end, size))
        self.end_headers()
        if self.command == 'HEAD':
            return
        with open(fp, 'rb') as f:
            f.seek(start)
            left = length
            while left > 0:
                chunk = f.read(min(262144, left))
                if not chunk:
                    break
                self.wfile.write(chunk)
                left -= len(chunk)

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        last_hit[0] = time.time()
        u = urllib.parse.urlsplit(self.path)
        parts = u.path.split('/')
        if len(parts) < 3 or parts[1] != TOKEN:
            return self._send(404)
        op = parts[2]
        q = urllib.parse.parse_qs(u.query)
        squeeze = q.get('c', ['0'])[0] == '1'
        try:
            if op == 'ping':
                return self._send(200, b'ok', 'text/plain')
            if op == 'f':                                   # fichier par chemin absolu
                ok, rp = allowed(q.get('p', [''])[0])
                return self._file(rp, squeeze) if ok else self._send(404)
            if op == 'gm':                                  # média d'un jeu (rom + balise gamelist)
                fp = media_file(q.get('rom', [''])[0], q.get('tag', [''])[0])
                ok, rp = allowed(fp) if fp else (False, '')
                return self._file(rp, squeeze) if ok else self._send(404)
            if op == 'es':                                  # route de l'API EmulationStation
                route = q.get('r', [''])[0]
                if not route.startswith('/'):
                    return self._send(404)
                if self.command == 'HEAD':
                    try:
                        lm = es_head(route)
                    except urllib.error.HTTPError as e:
                        return self._send(e.code)
                    return self._send(200, b'', 'application/octet-stream', {'Last-Modified': lm} if lm else None)
                try:
                    data, lm, ct = es_get(route)
                except urllib.error.HTTPError as e:
                    return self._send(e.code)
                if squeeze and len(data) > 100:
                    data = compress(data)
                    if data[:2] == b'\xff\xd8':
                        ct = 'image/jpeg'
                return self._send(200, data, ct or 'application/octet-stream', {'Last-Modified': lm} if lm else None)
            if op == 'size':
                return self._size(squeeze)
            if op == 'precache':
                return self._precache(q.get('keys', [''])[0], squeeze)
            if op == 'quit':
                self._send(200, b'bye', 'text/plain')
                threading.Thread(target=self.server.shutdown, daemon=True).start()
                return
        except (BrokenPipeError, ConnectionResetError):
            return
        except Exception as e:
            try:
                return self._send(500, str(e).encode('utf-8', 'replace'), 'text/plain')
            except Exception:
                return
        return self._send(404)

    # ── Poids des médias (screenshot, boîtier, logo) + estimation compressée ──
    def _size(self, squeeze):
        import random
        systems = [s for s in es_json('/systems')
                   if s.get('visible') == 'true' and s.get('name') not in HIDDEN
                   and s.get('collection') not in ('true', True)]
        seen = set(); total = 0
        for s in systems:
            for rom, m in gamelist_for(s['name']).items():
                for fp in (m.get('image'), m.get('thumbnail'), m.get('wheel') or m.get('marquee')):
                    if not fp or fp in seen:
                        continue
                    try:
                        total += os.path.getsize(fp)
                        seen.add(fp)
                    except Exception:
                        pass
        est = total
        if squeeze and FF and seen:
            sample = random.sample(sorted(seen), min(40, len(seen)))
            a = b = 0
            for fp in sample:
                try:
                    a += os.path.getsize(fp)
                    b += len(compressed_file(fp))
                except Exception:
                    pass
            if a > 0:
                est = int(total * b / a)
        return self._send(200, ('FOCSIZE %d %d %d' % (len(seen), total, est)).encode(), 'text/plain')

    # ── Mise en cache de tous les médias : flux « FOC » ──
    def _precache(self, keys_path, squeeze):
        self.send_response(200)
        self.send_header('Content-Type', 'application/octet-stream')
        self.send_header('Connection', 'close')
        self.end_headers()
        self.close_connection = True
        out = self.wfile
        cached = set()
        try:
            cached = set(open(keys_path).read().split())
        except Exception:
            pass
        systems = [s for s in es_json('/systems')
                   if s.get('visible') == 'true' and s.get('name') not in HIDDEN
                   and s.get('collection') not in ('true', True)]
        jobs = []
        for s in systems:
            try:
                games = es_json('/systems/%s/games' % urllib.parse.quote(s['name']))
            except Exception:
                continue
            for g in games:
                if g.get('hidden') == 'true':
                    continue
                rom = g.get('path') or ''
                for tag, alt in (('image', None), ('thumbnail', None), ('wheel', 'marquee')):
                    r = g.get(tag)
                    t = tag
                    if not r and alt:
                        r = g.get(alt); t = alt
                    if not r:
                        continue
                    k = hashlib.md5(r.encode('utf-8')).hexdigest()
                    if k in cached:
                        continue
                    cached.add(k)
                    jobs.append((k, r, rom, t))
        out.write(('FOCTOTAL %d\n' % len(jobs)).encode()); out.flush()

        def work(job):
            k, r, rom, tag = job
            try:
                fp = media_file(rom, tag) if rom else None
                if fp:
                    data = compressed_file(fp) if squeeze else open(fp, 'rb').read()
                    return (k, int(os.path.getmtime(fp)), data)
                data, lm, _ = es_get(r)           # repli : via EmulationStation
                mt = 1
                if lm:
                    try:
                        mt = int(parsedate_to_datetime(lm).timestamp())
                    except Exception:
                        pass
                if len(data) <= 100:
                    return (k, 0, None)
                return (k, mt, compress(data) if squeeze else data)
            except Exception:
                return (k, 0, None)

        workers = max(1, min(4, (os.cpu_count() or 2) - 1))   # un cœur laissé libre
        with ThreadPoolExecutor(workers) as ex:
            q = deque()
            def emit():
                k, mt, data = q.popleft().result()
                if data is None:
                    out.write(('FOCSKIP %s\n' % k).encode())
                else:
                    out.write(('FOCM %s %d %d\n' % (k, mt, len(data))).encode())
                    out.write(data)
            for job in jobs:
                q.append(ex.submit(work, job))
                while q and (len(q) > workers * 3 or q[0].done()):
                    emit()
                last_hit[0] = time.time()
            while q:
                emit()
        out.write(b'FOCEND\n'); out.flush()

def watchdog(srv):
    while True:
        time.sleep(30)
        if time.time() - last_hit[0] > 1800:
            srv.shutdown()
            return

def main():
    srv = None
    for port in range(18734, 18744):
        try:
            srv = ThreadingHTTPServer(('0.0.0.0', port), H)
            break
        except OSError:
            continue
    if srv is None:
        sys.exit(1)
    srv.daemon_threads = True
    with open(PID_FILE, 'w') as f:
        f.write(str(os.getpid()))
    with open(PORT_FILE, 'w') as f:
        f.write(str(srv.server_address[1]))
    threading.Thread(target=watchdog, args=(srv,), daemon=True).start()
    try:
        srv.serve_forever()
    finally:
        for fp in (PORT_FILE, PID_FILE):
            try:
                os.remove(fp)
            except Exception:
                pass

main()
''';

class MediaServer {
  MediaServer._();
  static final MediaServer instance = MediaServer._();

  SshService? _ssh;
  String _host = '';
  int _port = 0;
  String _token = '';
  bool _r = false;
  bool get _ready => _r;
  set _ready(bool v) {
    _r = v;
    if (active.value != v) active.value = v;
  }

  /// État affiché dans Système (serveur joignable ou repli SSH).
  final ValueNotifier<bool> active = ValueNotifier<bool>(false);

  /// Port utilisé (affichage).
  int get port => _port;
  Future<bool>? _starting;
  DateTime _lastRestart = DateTime.fromMillisecondsSinceEpoch(0);

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 2)
    ..idleTimeout = const Duration(seconds: 20)
    ..maxConnectionsPerHost = 6
    ..autoUncompress = false;

  bool get ready => _ready;

  /// Lance (ou relance) le serveur sur la Batocera connectée.
  Future<bool> start(SshService ssh) {
    _ssh = ssh;
    return _starting ??= _doStart().whenComplete(() => _starting = null);
  }

  Future<bool> _doStart() async {
    _ready = false;
    final ssh = _ssh;
    final client = ssh?.client;
    if (ssh == null || client == null || !ssh.isConnected) return false;
    _lastRestart = DateTime.now();
    try {
      final rnd = Random.secure();
      final token = List.generate(16, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      // Script envoyé par SFTP (une commande SSH de 20 Ko pouvait gêner les
      // autres commandes lancées en même temps à la connexion)
      await ssh.writeFileBytes('/tmp/foc_http.py', Uint8List.fromList(utf8.encode(_serverPy)));
      // Arrête l'éventuelle instance précédente (par son pid), puis démarre
      final cmd = "[ -f /tmp/foc_http.pid ] && kill \$(cat /tmp/foc_http.pid) 2>/dev/null; "
          "rm -f /tmp/foc_http.port /tmp/foc_http.pid; "
          "(setsid python3 /tmp/foc_http.py $token </dev/null >/dev/null 2>&1 &); "
          "i=0; while [ \$i -lt 30 ] && [ ! -s /tmp/foc_http.port ]; do sleep 0.2; i=\$((i+1)); done; "
          "cat /tmp/foc_http.port 2>/dev/null";
      final session = await client.execute(cmd);
      final out = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await session.done;
      final port = int.tryParse(utf8.decode(out, allowMalformed: true).trim()) ?? 0;
      if (port <= 0) return false;
      _host = ssh.host;
      _port = port;
      _token = token;
      // Le téléphone doit pouvoir joindre le port (pare-feu, réseau invité…)
      final ok = await _ping();
      _ready = ok;
      return ok;
    } catch (_) {
      _ready = false;
      return false;
    }
  }

  Future<bool> _ping() async {
    try {
      final req = await _http.getUrl(_uri('ping')).timeout(const Duration(seconds: 4));
      final res = await req.close().timeout(const Duration(seconds: 4));
      final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
      return res.statusCode == 200 && utf8.decode(body) == 'ok';
    } catch (_) {
      return false;
    }
  }

  /// Nouvelle connexion (peut-être une autre Batocera) : on oublie l'ancien
  /// serveur tout de suite, sinon des images pourraient venir de la mauvaise
  /// machine pendant les 2 s avant le redémarrage.
  void invalidate() {
    _ready = false;
  }

  /// Arrêt (déconnexion volontaire).
  Future<void> stop() async {
    final wasReady = _ready;
    _ready = false;
    if (wasReady) {
      try {
        final req = await _http.getUrl(_uri('quit')).timeout(const Duration(seconds: 2));
        await (await req.close().timeout(const Duration(seconds: 2))).drain<void>();
      } catch (_) {}
    }
  }

  // Erreur réseau : on repasse par SSH et on tente une relance (au plus 1 / 30 s)
  void _failed() {
    _ready = false;
    final ssh = _ssh;
    if (ssh != null && ssh.isConnected && DateTime.now().difference(_lastRestart).inSeconds > 30) {
      start(ssh);
    }
  }

  Uri _uri(String op, [Map<String, String>? q]) =>
      Uri(scheme: 'http', host: _host, port: _port, path: '/$_token/$op', queryParameters: q);

  static bool servable(String path) => path.startsWith('/userdata/') || path.startsWith('/usr/share/emulationstation/');

  /// Fichier par chemin absolu sur Batocera.
  Uri fileUrl(String path, {bool compress = false}) => _uri('f', {'p': path, if (compress) 'c': '1'});

  /// Média d'un jeu lu directement sur le disque (balise gamelist : video, manual…).
  Uri gameMediaUrl(String rom, String tag) => _uri('gm', {'rom': rom, 'tag': tag});

  /// Route de l'API EmulationStation (ex. /systems/x/games/id/media/image).
  Uri esUrl(String route, {bool compress = false}) => _uri('es', {'r': route, if (compress) 'c': '1'});

  /// Chemin disque ou route API → URL du serveur.
  Uri urlFor(String pathOrRoute, {bool compress = false}) =>
      servable(pathOrRoute) ? fileUrl(pathOrRoute, compress: compress) : esUrl(pathOrRoute, compress: compress);

  /// Télécharge en mémoire. null si indisponible / absent (→ repli SSH).
  Future<Uint8List?> getBytes(Uri uri, {Duration timeout = const Duration(seconds: 20)}) async {
    if (!_ready) return null;
    try {
      final req = await _http.getUrl(uri).timeout(const Duration(seconds: 3));
      final res = await req.close().timeout(timeout);
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      final b = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(timeout)) {
        b.add(chunk);
      }
      return b.takeBytes();
    } catch (_) {
      _failed();
      return null;
    }
  }

  /// Date de modification (en-tête Last-Modified), en secondes. -1 si inconnue.
  Future<int> lastModified(Uri uri) async {
    if (!_ready) return -1;
    try {
      final req = await _http.headUrl(uri).timeout(const Duration(seconds: 5));
      final res = await req.close().timeout(const Duration(seconds: 8));
      await res.drain<void>();
      if (res.statusCode != 200) return -1;
      final lm = res.headers.value(HttpHeaders.lastModifiedHeader);
      if (lm == null) return -1;
      return HttpDate.parse(lm).millisecondsSinceEpoch ~/ 1000;
    } catch (_) {
      return -1;
    }
  }

  /// La ressource existe-t-elle ? (HEAD 200)
  Future<bool> exists(Uri uri) async {
    if (!_ready) return false;
    try {
      final req = await _http.headUrl(uri).timeout(const Duration(seconds: 5));
      final res = await req.close().timeout(const Duration(seconds: 8));
      await res.drain<void>();
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Télécharge vers un fichier local. false si indisponible (→ repli SSH).
  Future<bool> downloadTo(Uri uri, File dest, {void Function(int got, int total)? onProgress}) async {
    if (!_ready) return false;
    IOSink? sink;
    try {
      final req = await _http.getUrl(uri).timeout(const Duration(seconds: 6));
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return false;
      }
      final total = res.contentLength;
      var got = 0;
      sink = dest.openWrite();
      await for (final chunk in res.timeout(const Duration(seconds: 60))) {
        sink.add(chunk);
        got += chunk.length;
        onProgress?.call(got, total);
      }
      await sink.close();
      sink = null;
      return true;
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await dest.exists()) await dest.delete();
      } catch (_) {}
      _failed();
      return false;
    }
  }

  /// Ouvre un flux (mise en cache de tous les médias). null si indisponible.
  Future<HttpClientResponse?> openStream(Uri uri) async {
    if (!_ready) return null;
    try {
      final req = await _http.getUrl(uri).timeout(const Duration(seconds: 6));
      final res = await req.close().timeout(const Duration(minutes: 5));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      return res;
    } catch (_) {
      _failed();
      return null;
    }
  }

  /// Pour les tests uniquement : utilise un serveur déjà lancé.
  void attachForTest(String host, int port, String token) {
    _host = host;
    _port = port;
    _token = token;
    _ready = true;
  }

  /// Infos pour refaire les URL dans un isolate (mise en cache en arrière-plan).
  ({String host, int port, String token}) get endpoint => (host: _host, port: _port, token: _token);
}
