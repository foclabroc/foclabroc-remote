import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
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

const _script = r'''
import sys, os, json, hashlib, urllib.request, urllib.parse
from email.utils import parsedate_to_datetime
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
    print('FOCSIZE %d %d' % (len(seen), total))
    sys.exit(0)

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
for r, k in jobs:
    try:
        with urllib.request.urlopen('http://127.0.0.1:1234' + r, timeout=20) as resp:
            data = resp.read()
            lm = resp.headers.get('Last-Modified')
        mt = 1
        if lm:
            try:
                mt = int(parsedate_to_datetime(lm).timestamp())
            except Exception:
                pass
        if len(data) <= 100:
            out.write(('FOCSKIP %s\n' % k).encode())
        else:
            out.write(('FOCM %s %d %d\n' % (k, mt, len(data))).encode())
            out.write(data)
    except Exception:
        out.write(('FOCSKIP %s\n' % k).encode())
    out.flush()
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
  dynamic _session;

  static Future<Directory> cacheFolder() async {
    return imageCacheDir();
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

  /// Poids des médias de la bibliothèque sur Batocera : (fichiers, octets).
  Future<(int, int)?> measure() async {
    try {
      await _installScript();
      final out = await _exec('python3 /tmp/foc_precache.py size 2>/dev/null');
      final m = RegExp(r'FOCSIZE (\d+) (\d+)').firstMatch(out);
      if (m == null) return null;
      return (int.parse(m.group(1)!), int.parse(m.group(2)!));
    } catch (_) {
      return null;
    }
  }

  void cancel() {
    _cancelled = true;
    try {
      _session?.close();
    } catch (_) {}
  }

  /// Télécharge les médias absents du cache. Renvoie le nombre de fichiers ajoutés.
  Future<int> run(void Function(PrecacheProgress) onProgress) async {
    final folder = await cacheFolder();
    // Clés déjà en cache → Batocera ne les renvoie pas
    final keys = <String>[];
    await for (final e in folder.list()) {
      final name = e.uri.pathSegments.isNotEmpty ? e.uri.pathSegments.last : '';
      if (e is File && name.length == 32 && !name.contains('.')) keys.add(name);
    }
    await _installScript();
    await ssh.writeFileBytes('/tmp/foc_cached_keys.txt', Uint8List.fromList(utf8.encode(keys.join('\n'))));
    if (_cancelled) return 0;

    final session = await ssh.client!.execute('python3 /tmp/foc_precache.py run /tmp/foc_cached_keys.txt 2>/dev/null');
    _session = session;
    var data = Uint8List(0);
    var off = 0;
    var total = 0, done = 0, added = 0, bytes = 0;
    (String, int, int)? pending; // clé, mtime, taille
    var finished = false;

    try {
      await for (final chunk in session.stdout) {
        if (_cancelled) break;
        // Ajoute le morceau reçu au tampon
        final rest = data.length - off;
        final nb = Uint8List(rest + chunk.length)
          ..setRange(0, rest, data, off)
          ..setRange(rest, rest + chunk.length, chunk);
        data = nb;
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
              onProgress(PrecacheProgress(done, total, bytes));
            } else if (parts.first == 'FOCSKIP') {
              done++;
              onProgress(PrecacheProgress(done, total, bytes));
            } else if (parts.first == 'FOCM' && parts.length >= 4) {
              pending = (parts[1], int.tryParse(parts[2]) ?? 1, int.tryParse(parts[3]) ?? 0);
            } else if (parts.first == 'FOCEND') {
              finished = true;
              break;
            }
          } else {
            final p = pending;
            if (data.length - off < p.$3) break;
            final body = Uint8List.sublistView(data, off, off + p.$3);
            off += p.$3;
            pending = null;
            try {
              await File('${folder.path}/${p.$1}').writeAsBytes(body, flush: false);
              await File('${folder.path}/${p.$1}.mtime').writeAsString('${p.$2 > 0 ? p.$2 : 1}');
              added++;
              bytes += p.$3;
            } catch (_) {}
            done++;
            onProgress(PrecacheProgress(done, total, bytes));
          }
        }
        if (finished) break;
      }
    } finally {
      try {
        session.close();
      } catch (_) {}
      _exec('rm -f /tmp/foc_precache.py /tmp/foc_cached_keys.txt').ignore();
    }
    return added;
  }
}
