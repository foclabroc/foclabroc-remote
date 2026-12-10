import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

// ═══════════════════════════════════════════════════════════════════════════
// Recherche des Batocera sur le réseau local (Wi-Fi du téléphone).
//
// 1. Parcourt le sous-réseau du téléphone (/24) : quelles machines ont le
//    port SSH (22) ouvert ? Connexions TCP simples, 64 à la fois.
// 2. Pour chacune, récupère son nom réseau :
//    - nom NetBIOS (Batocera partage /userdata en Samba → répond « BATOCERA »,
//      ou le nom que tu lui as donné),
//    - sinon nom DNS inverse (celui que la box affiche).
// 3. Une machine dont le nom contient « batocera » est marquée comme telle ;
//    les autres machines SSH sont listées aussi (Batocera renommée).
// Aucun identifiant n'est essayé : rien ne se connecte vraiment aux machines.
// Aucun texte affiché ici : identique en FR et en EN.
// ═══════════════════════════════════════════════════════════════════════════

class LanHost {
  final String ip;
  final String name;
  final bool batocera;
  const LanHost(this.ip, this.name, this.batocera);
}

class LanDiscovery {
  LanDiscovery._();

  /// Adresse IPv4 privée du téléphone (Wi-Fi de préférence), ou null.
  static Future<InternetAddress?> localAddress() async {
    try {
      final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      InternetAddress? best;
      for (final i in ifs) {
        for (final a in i.addresses) {
          if (!_isPrivate(a.address)) continue;
          final n = i.name.toLowerCase();
          if (n.startsWith('wlan') || n.startsWith('eth') || n.startsWith('en')) return a;
          best ??= a;
        }
      }
      return best;
    } catch (_) {
      return null;
    }
  }

  static bool _isPrivate(String ip) {
    final p = ip.split('.').map(int.tryParse).toList();
    if (p.length != 4 || p.contains(null)) return false;
    return p[0] == 192 && p[1] == 168 ||
        p[0] == 10 ||
        p[0] == 172 && p[1]! >= 16 && p[1]! <= 31;
  }

  /// Parcourt le sous-réseau. [onProgress] reçoit (adresses testées, total).
  /// [onFound] est appelé dès qu'une machine est identifiée.
  static Future<List<LanHost>> scan({
    int port = 22,
    void Function(int done, int total)? onProgress,
    void Function(LanHost host)? onFound,
    bool Function()? cancelled,
  }) async {
    final me = await localAddress();
    if (me == null) return const [];
    final base = me.address.substring(0, me.address.lastIndexOf('.') + 1);
    final targets = [for (var i = 1; i <= 254; i++) '$base$i']..remove(me.address);
    final found = <LanHost>[];
    var done = 0;
    var next = 0;

    Future<void> worker() async {
      while (next < targets.length) {
        if (cancelled?.call() ?? false) return;
        final ip = targets[next++];
        if (await _portOpen(ip, port)) {
          final h = await _identify(ip);
          found.add(h);
          onFound?.call(h);
        }
        done++;
        onProgress?.call(done, targets.length);
      }
    }

    await Future.wait(List.generate(64, (_) => worker()));
    found.sort((a, b) {
      if (a.batocera != b.batocera) return a.batocera ? -1 : 1;
      return _lastOctet(a.ip).compareTo(_lastOctet(b.ip));
    });
    return found;
  }

  static int _lastOctet(String ip) => int.tryParse(ip.split('.').last) ?? 0;

  static Future<bool> _portOpen(String ip, int port) async {
    try {
      final s = await Socket.connect(ip, port, timeout: const Duration(milliseconds: 450));
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<LanHost> _identify(String ip) async {
    var name = await _netbiosName(ip) ?? '';
    if (name.isEmpty) {
      try {
        final r = await InternetAddress(ip).reverse().timeout(const Duration(seconds: 1));
        if (r.host != ip) name = r.host.split('.').first;
      } catch (_) {}
    }
    return LanHost(ip, name, name.toLowerCase().contains('batocera'));
  }

  /// Nom NetBIOS (requête « node status » sur UDP 137, comme `nmblookup -A`).
  static Future<String?> _netbiosName(String ip) async {
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      final q = BytesBuilder()
        ..add([0x13, 0x37, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        ..addByte(0x20)
        // nom « * » + 15 octets nuls, encodage NetBIOS (2 lettres par octet)
        ..add('CKAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA'.codeUnits)
        ..add([0x00, 0x00, 0x21, 0x00, 0x01]);
      final completer = Completer<String?>();
      final s = sock;
      s.listen((e) {
        if (e != RawSocketEvent.read || completer.isCompleted) return;
        final d = s.receive();
        if (d == null) return;
        completer.complete(_parseNodeStatus(d.data));
      });
      s.send(q.toBytes(), InternetAddress(ip), 137);
      return await completer.future.timeout(const Duration(milliseconds: 900), onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      sock?.close();
    }
  }

  static String? _parseNodeStatus(Uint8List d) {
    // en-tête (12) + nom (34) + type/classe (4) + TTL (4) + longueur (2) = 56
    if (d.length < 57) return null;
    final count = d[56];
    var off = 57;
    for (var i = 0; i < count && off + 18 <= d.length; i++, off += 18) {
      final suffix = d[off + 15];
      final group = (d[off + 16] & 0x80) != 0;
      if (suffix == 0x00 && !group) {
        final n = String.fromCharCodes(d.sublist(off, off + 15)).trim();
        if (n.isNotEmpty) return n;
      }
    }
    return null;
  }
}
