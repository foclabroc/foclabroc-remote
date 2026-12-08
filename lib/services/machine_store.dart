import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'ssh_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Données gardées sur le téléphone, rangées PAR MACHINE Batocera :
//   <stockage interne>/machines/<id>/img_cache        images (jaquettes…)
//                                    library_offline  bibliothèque hors ligne
//                                    history_offline  historique hors ligne
// + préférences suffixées par l'id (jeux épinglés, compte RA).
//
// L'id est un identifiant aléatoire écrit une fois sur Batocera
// (/userdata/system/.foclabroc_remote_id) : il ne change pas avec l'IP.
// Connecté : la machine active est celle à laquelle on est connecté.
// Hors ligne : c'est la dernière utilisée, ou celle choisie dans la liste.
// Aucun texte affiché ici : identique en FR et en EN.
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

  /// Machine dont les données sont utilisées (vide = ancien rangement, avant v3.35).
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

  /// Lit (ou crée) l'identifiant de la machine sur Batocera.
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

  /// Connexion réussie : enregistre la machine et la rend active.
  static Future<void> setConnected(String id, {required String name, required String host}) async {
    final list = await machines();
    final first = list.isEmpty;
    list.removeWhere((m) => m.id == id);
    list.add(MachineInfo(id, name, host, DateTime.now()));
    await _saveMachines(list);
    // Première machine connue : elle récupère les données de l'ancien rangement
    if (first) await _migrateLegacy(id);
    await _setActive(id);
  }

  /// Hors ligne : choisit la machine dont on affiche les données.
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

  /// Dossier de données de la machine active (créé si besoin).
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

  /// Clé de préférence propre à la machine active.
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
      // Très ancien cache d'images (dossier temporaire, avant v3.34)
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
      // Préférences : jeux épinglés, compte RA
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

  /// Taille des données gardées pour une machine (octets).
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
