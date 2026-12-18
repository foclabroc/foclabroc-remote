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
      throw Exception('Not connected');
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
      throw Exception('Command error: $e');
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
    // setsid detaches the recorder from the SSH shell's process group:
    // otherwise closing the SSH channel sends it SIGHUP and corrupts the video.
    // Batocera 44 records with wf-recorder (Wayland / labwc): it must know
    // the Wayland display, which the batocera-record script doesn't set
    // (unlike batocera-screenshot) and which is missing in an SSH session.
    // We find it like Batocera does (getLocalWaylandDisplay), otherwise from
    // the wayland-N socket. No effect under X11 / older versions.
    final client = _client;
    if (client == null || !_connected) throw Exception('Not connected');
    await _launchRecord(client);
    var (running, log) = await _recordStatus(client);
    if (running == false && RegExp('hwupload|vulkan', caseSensitive: false).hasMatch(log)) {
      await _launchRecord(client, noVulkan: true);
      (running, log) = await _recordStatus(client);
    }
    if (running == false) {
      throw Exception('Recording did not start${log.isEmpty ? '' : '\n$log'}');
    }
  }

  // Vulkan encoder: on some machines Batocera 44's script picks it but
  // wf-recorder fails ("hwupload: A hardware device reference is required").
  // We then retry with Vulkan support hidden (small batocera-vulkan stand-in
  // put first in PATH, for this recording only): the script picks the next
  // encoder (V4L2 or software libx264).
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

  /// Recording running? (batocera-record is_running, Batocera 44+; null if unknown) + end of the log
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
    // Sent directly (not via execute(), which already wraps it in '…':
    // the nested quotes broke the command and the remux never ran).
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
    if (_client == null || !_connected) throw Exception('Not connected');
    final session = await _client!.execute(
      'cat /userdata/system/logs/$filename',
    );
    final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
    await session.done;
    final output = utf8.decode(bytes, allowMalformed: true).trim();
    return output.isEmpty ? '(empty file)' : output;
  }

  Future<String> readFile(String remotePath) async {
    if (_client == null || !_connected) throw Exception('Not connected');
    final q = remotePath.replaceAll("'", "'\\''");
    final session = await _client!.execute("cat '$q'");
    final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
    await session.done;
    // allowMalformed: a non-UTF8 file (Latin-1…) opens instead of throwing
    // (which gave an EMPTY editor, and an emptied file if saved).
    return utf8.decode(bytes, allowMalformed: true);
  }

  // Writes content as-is via SFTP (no shell involved: $VAR, $(…), \\ and
  // quotes are kept exactly). Existing file permissions (e.g. executable)
  // are preserved.
  Future<void> writeFileBytes(String remotePath, Uint8List data) async {
    if (_client == null || !_connected) throw Exception('Not connected');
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
    // Temporary HTTP server available: much faster than SFTP
    if (MediaServer.servable(remotePath) && MediaServer.instance.ready) {
      final b = await MediaServer.instance.getBytes(MediaServer.instance.fileUrl(remotePath));
      if (b != null) return b;
    }
    if (_client == null || !_connected) {
      throw Exception('Not connected');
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
  // Streaming download to disk. If `sftp` is provided, the channel is
  // reused and NOT closed here; otherwise a temporary channel is opened then
  // closed (before: never closed → 1 channel leaked per file).
  Future<void> downloadFileToDisk(String remotePath, String localPath,
      {void Function(int bytes)? onProgress, SftpClient? sftp}) async {
    // Temporary HTTP server available: much faster than SFTP
    if (sftp == null && MediaServer.servable(remotePath) && MediaServer.instance.ready) {
      final ok = await MediaServer.instance.downloadTo(
          MediaServer.instance.fileUrl(remotePath), File(localPath),
          onProgress: onProgress == null ? null : (got, _) => onProgress(got));
      if (ok) return;
    }
    if (_client == null || !_connected) throw Exception('Not connected');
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
            // Yield to the event loop every 512KB
            if (total % (512 * 1024) < chunk.length) {
              await Future.delayed(Duration.zero);
            }
          }
          await localFile.flush();
        } finally {
          // Closed even on cancellation/error: otherwise the file stays
          // locked and the rollback can't delete it.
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
    if (_client == null || !_connected) throw Exception('Not connected');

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

  // Opens a reusable SFTP channel (e.g. one per worker during a parallel
  // folder upload). The caller must close it with `close()`.
  Future<SftpClient> openSftp() async {
    if (_client == null || !_connected) {
      throw Exception('Not connected');
    }
    return _client!.sftp();
  }

  // Upload from a local path — streamed in chunks without loading it all in RAM.
  // If `sftp` is provided, the channel is reused and NOT closed here;
  // otherwise a temporary channel is opened then closed at the end.
  Future<void> uploadFileFromPath(
    String localPath,
    String remotePath, {
    void Function(int sent, int total)? onProgress,
    SftpClient? sftp,
  }) async {
    if (_client == null || !_connected) {
      throw Exception('Not connected');
    }
    final ioFile = File(localPath);
    final total = await ioFile.length();
    // Local open BEFORE the remote channel/file: if Android denies reading
    // (permission), the error surfaces cleanly here without creating an
    // empty file on Batocera. (`openRead()` also leaked an unhandled
    // exception into the logs.)
    final raf = await ioFile.open();
    final ownsSftp = sftp == null;
    SftpClient? sftpClient;
    try {
      sftpClient = sftp ?? await _client!.sftp();
      final remoteFile = await sftpClient.open(
        remotePath,
        mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.truncate,
      );

      const chunkSize = 256 * 1024; // 256KB per chunk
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
          // Backpressure: while the SFTP writer is paused (too much data
          // awaiting acknowledgement), don't read any more. Without this the
          // WHOLE file ended up in RAM (disk faster than network) → out of
          // memory crash on big files (ISO…), multiplied by parallel transfers.
          int waits = 0;
          while (controller.isPaused && !controller.isClosed) {
            if (!_connected) throw Exception('Not connected');
            // Periodic call: lets the caller cancel while waiting.
            if (++waits % 20 == 0) onProgress?.call(sent, total);
            await Future.delayed(const Duration(milliseconds: 10));
          }
        }
        await controller.close();
        await writeFuture;
      } catch (_) {
        // Interruption (cancellation thrown from onProgress, read error…):
        // cleanly close the stream so no SFTP write is left dangling, then
        // rethrow the error to the caller.
        if (!controller.isClosed) await controller.close();
        try { await writeFuture; } catch (_) {}
        rethrow;
      } finally {
        try { await remoteFile.close(); } catch (_) {}
      }
    } finally {
      try { await raf.close(); } catch (_) {}
      // Before: the SFTP channel was never closed (1 channel leaked per file)
      if (ownsSftp) sftpClient?.close();
    }
  }
}
