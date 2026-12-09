import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import 'media_server.dart';
import 'ssh_service.dart';
import '../utils/image_cache_dir.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Mise en cache de tous les médias « légers » de la bibliothèque
// (screenshot = image, boîtier = thumbnail, logo = wheel sinon marquee),
// pour qu'ils restent visibles hors ligne. Pas de vidéos, maps ni manuels.
//
// Transfert par le serveur HTTP temporaire (MediaServer) : Batocera lit les
// fichiers directement sur le disque (via les gamelist), les compresse en
// parallèle si demandé (versions compressées gardées sur Batocera pour les
// fois suivantes) et envoie tout d'un seul flux. Côté téléphone, réception
// dans un isolate (interface fluide).
//
// Les fichiers vont dans le cache de la Bibliothèque (clé = md5 de la route
// API, + fichier .mtime) : la fiche d'un jeu les retrouve directement.
// Aucun texte ici : identique en FR et en EN.
// ═══════════════════════════════════════════════════════════════════════════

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
  void Function()? _cancelWorker;

  /// Arrêt parce que Batocera ne répondait plus (ou serveur indisponible).
  bool stalled = false;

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

  Future<bool> _server() async {
    final srv = MediaServer.instance;
    if (srv.ready) return true;
    return srv.start(ssh);
  }

  /// Poids des médias de la bibliothèque sur Batocera :
  /// (fichiers, octets d'origine, octets estimés une fois compressés).
  Future<(int, int, int)?> measure() async {
    try {
      if (!await _server()) return null;
      final srv = MediaServer.instance;
      final e = srv.endpoint;
      final uri = Uri(scheme: 'http', host: e.host, port: e.port, path: '/${e.token}/size', queryParameters: {'c': '1'});
      final b = await srv.getBytes(uri, timeout: const Duration(minutes: 3));
      if (b == null) return null;
      final m = RegExp(r'FOCSIZE (\d+) (\d+) (\d+)').firstMatch(utf8.decode(b, allowMalformed: true));
      if (m == null) return null;
      return (int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
    } catch (_) {
      return null;
    }
  }

  void cancel() {
    _cancelled = true;
    _cancelWorker?.call();
  }

  /// Télécharge les médias absents du cache. Renvoie le nombre de fichiers ajoutés.
  /// [compress] : images compressées ; celles déjà en cache mais pas encore
  /// compressées sont alors retéléchargées (et remplacées) en version légère.
  Future<int> run(void Function(PrecacheProgress) onProgress, {bool compress = false}) async {
    if (!await _server()) {
      stalled = true;
      return 0;
    }
    final folder = await cacheFolder();
    // Clés déjà en cache → Batocera ne les renvoie pas
    final existing = <String>{};
    await for (final e in folder.list()) {
      final name = e.uri.pathSegments.isNotEmpty ? e.uri.pathSegments.last : '';
      if (e is File && name.length == 32 && !name.contains('.')) existing.add(name);
    }
    final index = await _loadIndex();
    final keys = compress ? existing.intersection(index) : existing;
    await ssh.writeFileBytes('/tmp/foc_cached_keys.txt', Uint8List.fromList(utf8.encode(keys.join('\n'))));
    if (_cancelled) return 0;

    final e = MediaServer.instance.endpoint;
    final uri = Uri(scheme: 'http', host: e.host, port: e.port, path: '/${e.token}/precache',
        queryParameters: {'keys': '/tmp/foc_cached_keys.txt', if (compress) 'c': '1'});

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
        'url': uri.toString(),
        'folder': folder.path,
        'idx': compress ? (await _indexFile()).path : '',
      }, onExit: fromWorker.sendPort, onError: fromWorker.sendPort);
      result = await done.future.timeout(const Duration(hours: 6), onTimeout: () => const {});
    } catch (_) {
    } finally {
      _cancelWorker = null;
      fromWorker.close();
      iso?.kill(priority: Isolate.beforeNextEvent);
      try {
        ssh.execute('rm -f /tmp/foc_cached_keys.txt').ignore();
      } catch (_) {}
    }
    stalled = result['stalled'] == true;
    final written = ((result['written'] as List?) ?? const []).cast<String>().toSet();
    // En mode compressé, l'isolate note lui-même les images compressées au fur
    // et à mesure (rien n'est perdu si le transfert est interrompu)
    if (!compress) await _unmarkCompressed(written.intersection(index));
    return (result['added'] as int?) ?? 0;
  }
}

// ─── Réception dans un isolate (interface libre) ────────────────────────────

Future<void> _precacheWorker(Map<String, Object> a) async {
  final port = a['port'] as SendPort;
  final cmdPort = ReceivePort();
  port.send(cmdPort.sendPort);
  var cancelled = false;
  HttpClient? http;
  cmdPort.listen((m) {
    if (m == 'cancel') {
      cancelled = true;
      try {
        http?.close(force: true);
      } catch (_) {}
    }
  });

  final folder = a['folder'] as String;
  final idxPath = a['idx'] as String;
  final written = <String>[];
  final toIndex = <String>[];
  void flushIndex() {
    if (idxPath.isEmpty || toIndex.isEmpty) return;
    try {
      File(idxPath).writeAsStringSync('${toIndex.join('\n')}\n', mode: FileMode.append);
    } catch (_) {}
    toIndex.clear();
  }

  var total = 0, done = 0, added = 0, bytes = 0;
  var stalled = false;
  var finished = false;
  var lastSent = DateTime.fromMillisecondsSinceEpoch(0);
  void progress({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(lastSent).inMilliseconds < 150) return;
    lastSent = now;
    port.send([done, total, bytes]);
  }

  try {
    http = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    final req = await http.getUrl(Uri.parse(a['url'] as String));
    final res = await req.close();
    if (res.statusCode != 200) throw 'http ${res.statusCode}';

    var data = Uint8List(0);
    var off = 0;
    (String, int, int)? pending; // clé, mtime, taille
    BytesBuilder? body;
    // Plus rien pendant 2 min (Batocera bloqué) → arrêt propre
    await for (final chunk in res.timeout(const Duration(minutes: 2))) {
      if (cancelled) break;
      if (off >= data.length) {
        data = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
      } else {
        final rest = data.length - off;
        final nb = Uint8List(rest + chunk.length)
          ..setRange(0, rest, data, off)
          ..setRange(rest, rest + chunk.length, chunk);
        data = nb;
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
            toIndex.add(p.$1);
            if (toIndex.length >= 50) flushIndex();
          } catch (_) {}
          done++;
          progress();
        }
      }
      if (finished) break;
    }
  } catch (_) {
  } finally {
    if (!finished && !cancelled) stalled = true;
    try {
      http?.close(force: true);
    } catch (_) {}
    flushIndex();
    progress(force: true);
    port.send(<String, Object>{'added': added, 'stalled': stalled, 'written': written});
    cmdPort.close();
  }
}
