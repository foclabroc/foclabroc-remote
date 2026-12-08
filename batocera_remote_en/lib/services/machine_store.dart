import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'ssh_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Data kept on the phone, stored PER Batocera MACHINE:
//   <internal storage>/machines/<id>/img_cache        images (boxart…)
//                                    library_offline  offline library
//                                    history_offline  offline history
// + preferences suffixed with the id (pinned games, RA account).
//
// The id is a random identifier written once on Batocera
// (/userdata/system/.foclabroc_remote_id): it doesn't change with the IP.
// Connected: the active machine is the one we're connected to.
// Offline: the last one used, or the one picked in the list.
// No displayed text here: identical in FR and EN.
// ═══════════════════════════════════════════════════════════════════════════

class MachineInfo {
  final String id;
  final String name;
  final String host;
  final DateTime lastSeen;
  const MachineInfo(this.id, this.name, this.host, this.lastSeen);

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'host': host, 'seen': lastSeen.toIso8601String()};
  static MachineInfo fromJson(Map<String, dynamic> j) => MachineInfo(
        '${j['id']}',
        '${j['name'] ?? ''}',
        '${j['host'] ?? ''}',
        DateTime.tryParse('${j['seen']}') ?? DateTime.fromMillisecondsSinceEpoch(0),
      );

  String get label => name.isNotEmpty ? name : host;
}

class MachineStore {
  MachineStore._();

  static const _kRegistry = 'machines_registry';
  static const _kActive = 'machines_active_id';
  static const _idFile = '/userdata/system/.foclabroc_remote_id';

  /// Machine whose data is used (empty = old layout, before v3.35).
  static final ValueNotifier<String> active = ValueNotifier('');
  static String get activeId => active.value;

  static bool _inited = false;
  static Future<void> init() async {
    if (_inited) return;
    _inited = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      active.value = prefs.getString(_kActive) ?? '';
    } catch (_) {}
  }

  /// Reads (or creates) the machine identifier on Batocera.
  static Future<String?> resolveId(SshService ssh) async {
    try {
      final client = ssh.client;
      if (client == null) return null;
      Future<String> run(String cmd) async {
        final s = await client.execute(cmd);
        final b = await s.stdout.fold<List<int>>([], (a, c) => a..addAll(c));
        await s.done;
        return utf8.decode(b, allowMalformed: true).trim();
      }
      var id = await run('cat $_idFile 2>/dev/null');
      if (!RegExp(r'^[a-f0-9]{16,64}$').hasMatch(id)) {
        final r = Random.secure();
        id = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
        await run('echo $id > $_idFile');
        final check = await run('cat $_idFile 2>/dev/null');
        if (check != id) return null;
      }
      return id;
    } catch (_) {
      return null;
    }
  }

  static Future<List<MachineInfo>> machines() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kRegistry);
      if (raw == null) return [];
      final list = (jsonDecode(raw) as List).map((e) => MachineInfo.fromJson(Map<String, dynamic>.from(e as Map))).toList()
        ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));
      return list;
    } catch (_) {
      return [];
    }
  }

  static Future<void> _saveMachines(List<MachineInfo> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kRegistry, jsonEncode(list.map((m) => m.toJson()).toList()));
  }

  /// Successful connection: registers the machine and makes it active.
  static Future<void> setConnected(String id, {required String name, required String host}) async {
    final list = await machines();
    final first = list.isEmpty;
    list.removeWhere((m) => m.id == id);
    list.add(MachineInfo(id, name, host, DateTime.now()));
    await _saveMachines(list);
    // First known machine: it inherits the data from the old layout
    if (first) await _migrateLegacy(id);
    await _setActive(id);
  }

  /// Offline: picks the machine whose data is shown.
  static Future<void> setOffline(String id) => _setActive(id);

  static Future<void> _setActive(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kActive, id);
    } catch (_) {}
    if (active.value != id) active.value = id;
  }

  static Future<Directory> _base() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/machines');
  }

  static const _legacyNames = {
    'img_cache': 'batocera_img_cache',
    'library_offline': 'library_offline',
    'history_offline': 'history_offline',
  };

  /// Data folder of the active machine (created if needed).
  static Future<Directory> dir(String sub) async {
    await init();
    final support = await getApplicationSupportDirectory();
    final id = activeId;
    final d = id.isEmpty
        ? Directory('${support.path}/${_legacyNames[sub] ?? sub}')
        : Directory('${(await _base()).path}/$id/$sub');
    if (!await d.exists()) await d.create(recursive: true);
    return d;
  }

  /// Preference key specific to the active machine.
  static String prefKey(String base) => activeId.isEmpty ? base : '${base}_$activeId';

  static Future<void> _migrateLegacy(String id) async {
    try {
      final support = await getApplicationSupportDirectory();
      final tmp = await getTemporaryDirectory();
      final target = Directory('${(await _base()).path}/$id');
      if (!await target.exists()) await target.create(recursive: true);
      for (final e in _legacyNames.entries) {
        final old = Directory('${support.path}/${e.value}');
        final dest = Directory('${target.path}/${e.key}');
        if (await old.exists() && !await dest.exists()) {
          try {
            await old.rename(dest.path);
          } catch (_) {}
        }
      }
      // Very old image cache (temp folder, before v3.34)
      final oldTmp = Directory('${tmp.path}/batocera_img_cache');
      if (await oldTmp.exists()) {
        final dest = Directory('${target.path}/img_cache');
        if (!await dest.exists()) await dest.create(recursive: true);
        await for (final f in oldTmp.list()) {
          if (f is! File) continue;
          final to = File('${dest.path}/${f.uri.pathSegments.last}');
          if (await to.exists()) continue;
          try {
            await f.rename(to.path);
          } catch (_) {}
        }
        try {
          await oldTmp.delete(recursive: true);
        } catch (_) {}
      }
      // Preferences: pinned games, RA account
      final prefs = await SharedPreferences.getInstance();
      final pinned = prefs.getStringList('pinned_games');
      if (pinned != null && prefs.getStringList('pinned_games_$id') == null) {
        await prefs.setStringList('pinned_games_$id', pinned);
        await prefs.remove('pinned_games');
      }
      final ra = prefs.getString('ra_conf_cache');
      if (ra != null && prefs.getString('ra_conf_cache_$id') == null) {
        await prefs.setString('ra_conf_cache_$id', ra);
        await prefs.remove('ra_conf_cache');
      }
    } catch (_) {}
  }

  /// Size of the data kept for a machine (bytes).
  static Future<int> sizeOf(String id) async {
    try {
      final d = Directory('${(await _base()).path}/$id');
      if (!await d.exists()) return 0;
      var total = 0;
      await for (final e in d.list(recursive: true)) {
        if (e is File) total += await e.length();
      }
      return total;
    } catch (_) {
      return 0;
    }
  }
}
