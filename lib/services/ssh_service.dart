import 'dart:io';
import 'dart:async';
import 'dart:typed_data';
import 'dart:convert';
import 'package:dartssh2/dartssh2.dart';
import 'media_server.dart';

class SshService {
  SSHClient? _client;
  bool _connected = false;
  Timer? _keepAlive;
  String _host = '';

  bool get isConnected => _connected;
  SSHClient? get client => _client;
  String get host => _host;

  Future<bool> connect({
    required String host,
    required int port,
    required String username,
    required String password,
  }) async {
    try {
      _host = host;
      final socket = await SSHSocket.connect(host, port,
          timeout: const Duration(seconds: 5)); // réduit de 10s à 5s
      _client = SSHClient(
        socket,
        username: username,
        onPasswordRequest: () => password,
        // Algorithmes rapides en priorité
        algorithms: const SSHAlgorithms(
          kex: [SSHKexType.x25519],
          cipher: [SSHCipherType.aes128ctr, SSHCipherType.aes256ctr],
          mac: [SSHMacType.hmacSha1, SSHMacType.hmacSha256],
        ),
      );
      await _client!.authenticated.timeout(const Duration(seconds: 10));
      _connected = true;
      _startKeepAlive();
      return true;
    } catch (e) {
      _connected = false;
      try { _client?.close(); } catch (_) {}
      _client = null;
      return false;
    }
  }

  Future<void> disconnect() async {
    await stopTunnel();
    _keepAlive?.cancel();
    _keepAlive = null;
    _client?.close();
    _client = null;
    _connected = false;
  }

  void _startKeepAlive() {
    _keepAlive?.cancel();
    _keepAlive = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (_client == null || !_connected) {
        _keepAlive?.cancel();
        return;
      }
      try {
        // Délai max : si le réseau tombe sans erreur, la commande ne
        // répondrait jamais et la coupure ne serait pas détectée.
        final session = await _client!
            .execute('echo ok')
            .timeout(const Duration(seconds: 10));
        await session.done.timeout(const Duration(seconds: 10));
      } catch (_) {
        // Connexion perdue
        _connected = false;
        _keepAlive?.cancel();
        try { _client?.close(); } catch (_) {}
      }
    });
  }

  bool _isBannerLine(String line) {
    if (line.isEmpty) return false;
    final t = line.trimLeft();
    return t.startsWith('_') ||
        t.startsWith('(') ||
        t.startsWith(')') ||
        line.startsWith('--') ||
        line.contains('R E A D Y') ||
        line.contains('READY   TO   RETRO') ||
        line.contains('batocera-check-updates') ||
        line.contains('butterfly') ||
        line.contains('type \'batocera') ||
        line.contains('add \'butterfly') ||
        line.contains('/dev/tty');
  }


  Future<String> execute(String command) async {
    if (_client == null || !_connected) {
      throw Exception('Non connecté');
    }
    try {
      // </dev/null évite le /dev/tty, 2>/dev/null supprime stderr
      final session = await _client!.execute(
        'bash -l -c \'$command\' </dev/null 2>/dev/null',
      );
      final stdoutBytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      session.stderr.drain();
      await session.done;
      final output = utf8.decode(stdoutBytes, allowMalformed: true)
          .split('\n')
          .where((line) => !_isBannerLine(line))
          .join('\n');
      return output.trim();
    } catch (e) {
      throw Exception('Erreur commande: $e');
    }
  }

  // ─── Gestion des jeux ───────────────────────────────────────────────────────

  Future<List<Map<String, String>>> listRoms() async {
    final raw = await execute(
      "find /userdata/roms -maxdepth 2 -type f "
      r"\( -name '*.zip' -o -name '*.7z' -o -name '*.rom' -o -name '*.iso' "
      r"-o -name '*.chd' -o -name '*.nes' -o -name '*.snes' -o -name '*.bin' "
      r"-o -name '*.img' -o -name '*.cue' -o -name '*.gba' -o -name '*.n64' "
      r"-o -name '*.nds' -o -name '*.gb' -o -name '*.gbc' -o -name '*.md' "
      r"-o -name '*.smd' -o -name '*.gg' -o -name '*.pce' \) "
      "2>/dev/null | head -200",
    );
    if (raw.isEmpty) return [];
    return raw.split('\n').where((l) => l.isNotEmpty).map((path) {
      final parts = path.split('/');
      final system = parts.length >= 4 ? parts[3] : 'unknown';
      final name = parts.last.replaceAll(RegExp(r'\.[^.]+$'), '');
      return {'name': name, 'system': system, 'path': path};
    }).toList();
  }

  Future<void> launchGame(String romPath) async {
    await execute('batocera-es-swissknife --emulator auto --rom "$romPath" &');
  }

  Future<void> quitEmulationStation() async {
    await execute('batocera-es-swissknife --es-quit 2>/dev/null || pkill emulationstation');
  }

  // ─── Gestion système ────────────────────────────────────────────────────────

  Future<void> reboot() async {
    await execute('reboot');
    _connected = false;
  }

  Future<void> shutdown() async {
    await execute('poweroff');
    _connected = false;
  }

  Future<void> setVolume(int percent) async {
    await execute(
      'amixer sset Master $percent% 2>/dev/null || '
      'pactl set-sink-volume @DEFAULT_SINK@ $percent%',
    );
    // Sauvegarder dans batocera.conf pour persistance
    try {
      final session = await _client!.execute(
        'batocera-settings-set audio.volume $percent 2>/dev/null; '
        'sed -i s/^audio\\.volume=.*/audio.volume=$percent/ /userdata/system/batocera.conf 2>/dev/null',
      );
      await session.done;
    } catch (_) {}
  }

  Future<int> getVolume() async {
    try {
      // Utiliser client direct pour éviter les problèmes d'échappement avec bash -l -c
      final session = await _client!.execute(
        'grep audio.volume= /userdata/system/batocera.conf 2>/dev/null | grep -v boost | grep -v pcengine | cut -d= -f2 | head -1',
      );
      final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await session.done;
      final out = utf8.decode(bytes, allowMalformed: true).trim();
      final v = int.tryParse(out);
      if (v != null && v >= 0 && v <= 100) return v;
      return 50;
    } catch (_) {
      return 50;
    }
  }

  Future<String> getSystemInfo() async {
    return await execute(
      'echo "Hostname: \$(hostname)" && '
      // Pas d'apostrophe ici : execute() enveloppe déjà la commande dans '…'
      'echo "IP: \$(hostname -I | cut -d" " -f1)" && '
      'echo "Uptime: \$(uptime -p)" && '
      'echo "Batocera: \$(cat /usr/share/batocera/batocera.version 2>/dev/null || echo N/A)" && '
      'echo "Temp: \$(( \$(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo 0) / 1000 )) °C" && '
      'echo "Disk: \$(df -h /userdata 2>/dev/null | awk "NR==2 {print \\\$5}")"',
    );
  }

  Future<String> getCurrentGame() async {
    return await execute(
      'cat /var/run/batocera-info 2>/dev/null || echo ""',
    );
  }

  // ─── Capture ────────────────────────────────────────────────────────────────

  Future<void> screenshot() async {
    await execute('batocera-screenshot');
  }

  Future<void> startRecord() async {
    // setsid détache l'enregistreur du process group du shell SSH : sans ça,
    // la fermeture du canal SSH lui envoie SIGHUP et corrompt la vidéo.
    // Batocera 44 enregistre avec wf-recorder (Wayland / labwc) : il doit
    // connaître l'écran Wayland, que le script batocera-record ne renseigne
    // pas (contrairement à batocera-screenshot) et qui manque dans une
    // session SSH. On le retrouve comme Batocera (getLocalWaylandDisplay),
    // sinon d'après le socket wayland-N. Sans effet sous X11 / anciennes versions.
    final client = _client;
    if (client == null || !_connected) throw Exception('Non connecté');
    await _launchRecord(client);
    var (running, log) = await _recordStatus(client);
    if (running == false && RegExp('hwupload|vulkan', caseSensitive: false).hasMatch(log)) {
      await _launchRecord(client, noVulkan: true);
      (running, log) = await _recordStatus(client);
    }
    if (running == false) {
      throw Exception('L\'enregistrement n\'a pas démarré${log.isEmpty ? '' : '\n$log'}');
    }
  }

  // Encodeur Vulkan : sur certaines machines, le script de Batocera 44 le
  // choisit mais wf-recorder échoue (« hwupload : A hardware device reference
  // is required »). On relance alors en masquant la prise en charge Vulkan
  // (petit remplaçant de batocera-vulkan placé en tête du PATH, pour cet
  // enregistrement seulement) : le script prend l'encodeur suivant (V4L2 ou
  // logiciel libx264).
  Future<void> _launchRecord(SSHClient client, {bool noVulkan = false}) async {
    final session = await client.execute(
      'export XDG_RUNTIME_DIR="\${XDG_RUNTIME_DIR:-/var/run}"; '
      'if [ -z "\$WAYLAND_DISPLAY" ]; then '
      'WAYLAND_DISPLAY=\$(getLocalWaylandDisplay 2>/dev/null); '
      '[ -n "\$WAYLAND_DISPLAY" ] || WAYLAND_DISPLAY=\$(ls "\$XDG_RUNTIME_DIR" 2>/dev/null | grep -E "^wayland-[0-9]+\$" | head -1); '
      '[ -n "\$WAYLAND_DISPLAY" ] && export WAYLAND_DISPLAY; '
      'fi; '
      '${noVulkan ? r'''real=$(command -v batocera-vulkan); if [ -n "$real" ]; then d=/tmp/.foc-rec-bin; mkdir -p "$d"; printf '#!/bin/sh\n[ "$1" = supportsEncoding ] && exit 0\nexec %s "$@"\n' "$real" > "$d/batocera-vulkan"; chmod +x "$d/batocera-vulkan"; export PATH="$d:$PATH"; fi; ''' : ''}'
      'setsid batocera-record start </dev/null >/dev/null 2>&1 &',
    );
    await session.done;
  }

  /// Enregistrement actif ? (batocera-record is_running, Batocera 44+ ; null si inconnu) + fin du journal
  Future<(bool?, String)> _recordStatus(SSHClient client) async {
    await Future.delayed(const Duration(milliseconds: 1500));
    final s2 = await client.execute(
        'batocera-record is_running 2>/dev/null; echo "--LOG--"; tail -n 4 /userdata/system/logs/recording.log 2>/dev/null');
    final out = utf8.decode(await s2.stdout.fold<List<int>>([], (a, b) => a..addAll(b)), allowMalformed: true);
    await s2.done;
    final parts = out.split('--LOG--');
    final r = parts.first.trim();
    return (r == 'true' ? true : (r == 'false' ? false : null), parts.length > 1 ? parts[1].trim() : '');
  }

  Future<void> stopRecord() async {
    await execute('batocera-record stop');
    // Remux MKV → MKV en arrière-plan pour régénérer l'index (cues) et permettre
    // le seek. -c copy = pas de réencodage. Détaché via setsid pour ne pas bloquer
    // l'UI : le fichier sera ré-indexé ~2s après le stop, lecture immédiate OK.
    // Commande envoyée directement (pas via execute() qui l'enveloppe déjà
    // dans '…' : les apostrophes imbriquées cassaient la commande, le remux
    // ne tournait jamais).
    final client = _client;
    if (client == null || !_connected) return;
    final session = await client.execute(
      'setsid sh -c \''
      'sleep 1; '
      'mkv=\$(ls -t /userdata/recordings/*.mkv 2>/dev/null | grep -v "\\.tmp\\.mkv\$" | head -1); '
      '[ -n "\$mkv" ] && [ -s "\$mkv" ] || exit 0; '
      'tmp="\${mkv%.mkv}.tmp.mkv"; '
      'ffmpeg -y -i "\$mkv" -c copy -map 0 "\$tmp" </dev/null >/dev/null 2>&1; '
      'if [ -s "\$tmp" ]; then mv -f "\$tmp" "\$mkv"; else rm -f "\$tmp"; fi'
      '\' </dev/null >/dev/null 2>&1 &',
    );
    await session.done;
  }

  // ─── Logs & fichiers (sans bash -l pour éviter le banner) ───────────────────

  Future<String> readLog(String filename) async {
    if (_client == null || !_connected) throw Exception('Non connecté');
    final session = await _client!.execute(
      'cat /userdata/system/logs/$filename',
    );
    final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
    await session.done;
    final output = utf8.decode(bytes, allowMalformed: true).trim();
    return output.isEmpty ? '(fichier vide)' : output;
  }

  Future<String> readFile(String remotePath) async {
    if (_client == null || !_connected) throw Exception('Non connecté');
    final q = remotePath.replaceAll("'", "'\\''");
    final session = await _client!.execute("cat '$q'");
    final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
    await session.done;
    // allowMalformed : un fichier non-UTF8 (Latin-1…) s'ouvre au lieu de lever
    // une erreur (qui donnait un éditeur VIDE, et un fichier vidé si on enregistrait).
    return utf8.decode(bytes, allowMalformed: true);
  }

  // Écrit un contenu tel quel via SFTP (aucun passage par le shell : les
  // $VAR, $(…), \\ et apostrophes sont conservés à l'identique). Les droits
  // du fichier existant (ex. exécutable) sont préservés.
  Future<void> writeFileBytes(String remotePath, Uint8List data) async {
    if (_client == null || !_connected) throw Exception('Non connecté');
    final sftp = await _client!.sftp();
    try {
      final file = await sftp.open(
        remotePath,
        mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.truncate,
      );
      try {
        await file.writeBytes(data);
      } finally {
        await file.close();
      }
    } finally {
      sftp.close();
    }
  }

  // ─── Téléchargement SFTP ────────────────────────────────────────────────────

  Future<Uint8List> downloadFile(String remotePath) async {
    // Serveur HTTP temporaire disponible : bien plus rapide que SFTP
    if (MediaServer.servable(remotePath) && MediaServer.instance.ready) {
      final b = await MediaServer.instance.getBytes(MediaServer.instance.fileUrl(remotePath));
      if (b != null) return b;
    }
    if (_client == null || !_connected) {
      throw Exception('Non connecté');
    }
    // Canal SFTP et fichier fermés même en cas d'erreur (avant : 1 canal
    // fuité à chaque appel → logos, images du jeu en cours, scraps…)
    final sftp = await _client!.sftp();
    final chunks = <Uint8List>[];
    try {
      final file = await sftp.open(remotePath);
      try {
        await for (final chunk in file.read()) {
          chunks.add(chunk);
        }
      } finally {
        try { await file.close(); } catch (_) {}
      }
    } finally {
      sftp.close();
    }
    final total = chunks.fold<int>(0, (s, c) => s + c.length);
    final result = Uint8List(total);
    int offset = 0;
    for (final chunk in chunks) {
      result.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    return result;
  }

  // Stream direct vers disque (pour les gros fichiers)
  // Téléchargement vers le disque, en streaming. Si `sftp` est fourni, le
  // canal est réutilisé et n'est PAS fermé ici ; sinon un canal temporaire
  // est ouvert puis fermé (avant : jamais fermé → 1 canal fuité par fichier).
  Future<void> downloadFileToDisk(String remotePath, String localPath,
      {void Function(int bytes)? onProgress, SftpClient? sftp}) async {
    // Serveur HTTP temporaire disponible : bien plus rapide que SFTP
    if (sftp == null && MediaServer.servable(remotePath) && MediaServer.instance.ready) {
      final ok = await MediaServer.instance.downloadTo(
          MediaServer.instance.fileUrl(remotePath), File(localPath),
          onProgress: onProgress == null ? null : (got, _) => onProgress(got));
      if (ok) return;
    }
    if (_client == null || !_connected) throw Exception('Non connecté');
    final ownsSftp = sftp == null;
    SftpClient? sftpClient;
    try {
      sftpClient = sftp ?? await _client!.sftp();
      final remoteFile = await sftpClient.open(remotePath);
      try {
        final localFile = File(localPath).openWrite();
        try {
          int total = 0;
          await for (final chunk in remoteFile.read()) {
            localFile.add(chunk);
            total += chunk.length;
            onProgress?.call(total);
            // Cède le contrôle à l'event loop tous les 512KB
            if (total % (512 * 1024) < chunk.length) {
              await Future.delayed(Duration.zero);
            }
          }
          await localFile.flush();
        } finally {
          // Fermé même en cas d'annulation/erreur : sinon le fichier reste
          // verrouillé et le rollback ne peut pas le supprimer.
          try { await localFile.close(); } catch (_) {}
        }
      } finally {
        try { await remoteFile.close(); } catch (_) {}
      }
    } finally {
      if (ownsSftp) sftpClient?.close();
    }
  }

  // ─── Tunnel SSH local → Batocera:1234 ───────────────────────────────────────

  ServerSocket? _tunnelServer;
  int _tunnelPort = 0;

  int get tunnelPort => _tunnelPort;
  bool get hasTunnel => _tunnelServer != null;

  Future<int> startTunnel() async {
    if (_tunnelServer != null) return _tunnelPort;
    if (_client == null || !_connected) throw Exception('Non connecté');

    _tunnelServer = await ServerSocket.bind('127.0.0.1', 0);
    _tunnelPort = _tunnelServer!.port;

    _tunnelServer!.listen((socket) async {
      try {
        final forward = await _client!.forwardLocal('127.0.0.1', 1234);
        socket.cast<List<int>>().pipe(forward.sink).catchError((_) {});
        forward.stream.cast<List<int>>().pipe(socket).catchError((_) {});
      } catch (_) {
        socket.destroy();
      }
    });

    return _tunnelPort;
  }

  Future<void> stopTunnel() async {
    await _tunnelServer?.close();
    _tunnelServer = null;
    _tunnelPort = 0;
  }

  // ─── Upload SFTP ─────────────────────────────────────────────────────────────

  // Ouvre un canal SFTP réutilisable (ex : un par worker lors d'un envoi de
  // dossier en parallèle). L'appelant doit le fermer avec `close()`.
  Future<SftpClient> openSftp() async {
    if (_client == null || !_connected) {
      throw Exception('Non connecté');
    }
    return _client!.sftp();
  }

  // Upload depuis un chemin local — stream par chunks sans tout charger en RAM.
  // Si `sftp` est fourni, le canal est réutilisé et n'est PAS fermé ici ;
  // sinon un canal temporaire est ouvert puis fermé à la fin.
  Future<void> uploadFileFromPath(
    String localPath,
    String remotePath, {
    void Function(int sent, int total)? onProgress,
    SftpClient? sftp,
  }) async {
    if (_client == null || !_connected) {
      throw Exception('Non connecté');
    }
    final ioFile = File(localPath);
    final total = await ioFile.length();
    // Ouverture locale AVANT le canal/fichier distant : si Android refuse la
    // lecture (permission), l'erreur remonte proprement ici, sans créer de
    // fichier vide sur Batocera. (`openRead()` laissait aussi fuiter une
    // exception non gérée dans les logs.)
    final raf = await ioFile.open();
    final ownsSftp = sftp == null;
    SftpClient? sftpClient;
    try {
      sftpClient = sftp ?? await _client!.sftp();
      final remoteFile = await sftpClient.open(
        remotePath,
        mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.truncate,
      );

      const chunkSize = 256 * 1024; // 256KB par chunk
      int sent = 0;
      final controller = StreamController<Uint8List>();
      final writeFuture = remoteFile.write(controller.stream);

      try {
        while (true) {
          final chunk = await raf.read(chunkSize);
          if (chunk.isEmpty) break;
          controller.add(chunk);
          sent += chunk.length;
          onProgress?.call(sent, total);
          await Future.delayed(Duration.zero);
          // Contre-pression : tant que le writer SFTP est en pause (trop de
          // données en attente d'accusé de réception), on n'en lit pas plus.
          // Sans ça, le fichier ENTIER finissait en RAM (disque plus rapide
          // que le réseau) → plantage mémoire sur les gros fichiers (ISO…),
          // multiplié par le nombre de transferts parallèles.
          int waits = 0;
          while (controller.isPaused && !controller.isClosed) {
            if (!_connected) throw Exception('Non connecté');
            // Rappel périodique : laisse l'appelant annuler pendant l'attente.
            if (++waits % 20 == 0) onProgress?.call(sent, total);
            await Future.delayed(const Duration(milliseconds: 10));
          }
        }
        await controller.close();
        await writeFuture;
      } catch (_) {
        // Interruption (annulation levée depuis onProgress, erreur de
        // lecture…) : on ferme proprement le flux pour ne pas laisser
        // d'écriture SFTP orpheline, puis on relance l'erreur à l'appelant.
        if (!controller.isClosed) await controller.close();
        try { await writeFuture; } catch (_) {}
        rethrow;
      } finally {
        try { await remoteFile.close(); } catch (_) {}
      }
    } finally {
      try { await raf.close(); } catch (_) {}
      // Avant : le canal SFTP n'était jamais fermé (1 canal fuité par fichier)
      if (ownsSftp) sftpClient?.close();
    }
  }
}
