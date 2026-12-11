import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../models/app_state.dart';
import 'game_detail_screen.dart';
import '../theme/app_theme.dart';
import '../utils/cheevos.dart';
import '../widgets/ui_kit.dart';
import '../utils/image_cache_dir.dart';
import '../services/machine_store.dart';
import '../widgets/machine_picker.dart';
import '../services/media_server.dart';
import '../widgets/game_options_sheet.dart';
import '../widgets/missing_media_sheet.dart';

const _libraryScript = r'''
import json, gzip, base64, time, urllib.request, urllib.parse
def get(p):
    with urllib.request.urlopen('http://127.0.0.1:1234' + p, timeout=30) as r:
        return json.loads(r.read().decode('utf-8', 'replace'))
systems = get('/systems')
games = {}
for s in systems:
    if s.get('visible') != 'true':
        continue
    try:
        games[s['name']] = get('/systems/%s/games' % urllib.parse.quote(s['name']))
    except Exception:
        games[s['name']] = None
    time.sleep(0.03)
data = json.dumps({'systems': systems, 'games': games}).encode('utf-8')
print('FOC_LIB_B64' + base64.b64encode(gzip.compress(data)).decode('ascii'))
''';

// Systems never shown in the Library
// Search: case and accent insensitive ("pokemon" finds "Pokémon").
// The normalized name is kept in the game so it's computed only once.
const _kAccents = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'ç': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y', 'œ': 'oe', 'æ': 'ae',
};

String _norm(String s) {
  final b = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    b.write(_kAccents[c] ?? c);
  }
  return b.toString();
}

bool _matches(Map g, String q) {
  if (q.isEmpty) return true;
  final name = (g['name'] ?? '').toString();
  if (g['_nsrc'] != name) {
    g['_nsrc'] = name;
    g['_n'] = _norm(name);
  }
  return (g['_n'] as String).contains(q);
}

/// Game name with the searched letters highlighted.
Widget _highlightName(String name, String q, TextStyle style) {
  final n = _norm(name);
  final i = q.isEmpty ? -1 : n.indexOf(q);
  if (i < 0 || n.length != name.length) {
    return Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: style);
  }
  return Text.rich(
    TextSpan(style: style, children: [
      TextSpan(text: name.substring(0, i)),
      TextSpan(
          text: name.substring(i, i + q.length),
          style: const TextStyle(color: AppColors.warning, fontWeight: FontWeight.w800)),
      TextSpan(text: name.substring(i + q.length)),
    ]),
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
  );
}

/// Opens a screen after closing the keyboard: otherwise, on return, Flutter
/// gives focus back to the search field and the keyboard pops up by itself.
Future<T?> _pushClean<T extends Object?>(BuildContext context, Route<T> route) {
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(context).push(route);
}

const _kHiddenSystems = {
  'all', 'recordings', 'imageviewer', 'favorites', 'recent', 'flatpak', 'odcommander',
};

bool _keepSys(Map<String, dynamic> s) =>
    s['visible'] == 'true' && !_kHiddenSystems.contains(s['name']);

/// Decodes the library script output (gzip + base64 + JSON) into
/// sorted systems and games. Runs in an isolate: several MB to process,
/// it must not block the UI.
Map<String, dynamic>? _decodeLibraryFull(String out) {
  final i = out.indexOf('FOC_LIB_B64');
  if (i < 0) return null;
  try {
    final raw = gzip.decode(base64Decode(out.substring(i + 'FOC_LIB_B64'.length).trim()));
    final data = jsonDecode(utf8.decode(raw, allowMalformed: true)) as Map<String, dynamic>;
    final systems = (data['systems'] as List)
        .map((s) => Map<String, dynamic>.from(s as Map))
        .where(_keepSys)
        .toList()
      ..sort((a, b) => (a['fullname'] ?? '').toString().compareTo((b['fullname'] ?? '').toString()));
    final games = data['games'] as Map<String, dynamic>;
    final all = <Map<String, dynamic>>[];
    for (final s in systems) {
      final list = games[s['name']];
      if (list is! List) continue;
      for (final g in list) {
        final m = Map<String, dynamic>.from(g as Map);
        if (m['hidden'] == 'true') continue;
        m['_systemName'] = s['name'];
        m['_systemFullname'] = s['fullname'] ?? s['name'];
        all.add(m);
      }
    }
    all.sort((a, b) => (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));
    return {'systems': systems, 'games': all};
  } catch (_) {
    return null;
  }
}

/// Reads the offline copy (new format: raw script output;
/// old format: JSON). Runs in an isolate.
Map<String, dynamic>? _decodeSnapshot(String content) {
  try {
    if (content.startsWith('FOC_SNAPSHOT2 ')) {
      final nl = content.indexOf('\n');
      final lib = _decodeLibraryFull(content.substring(nl + 1));
      if (lib == null) return null;
      return {'date': content.substring('FOC_SNAPSHOT2 '.length, nl).trim(), ...lib};
    }
    final data = jsonDecode(content) as Map<String, dynamic>;
    return {
      'date': data['date']?.toString(),
      'systems': (data['systems'] as List).map((s) => Map<String, dynamic>.from(s as Map)).toList(),
      'games': (data['games'] as List).map((g) => Map<String, dynamic>.from(g as Map)).toList(),
    };
  } catch (_) {
    return null;
  }
}

class GamesScreen extends StatefulWidget {
  const GamesScreen({super.key});

  @override
  State<GamesScreen> createState() => _GamesScreenState();
}

class _GamesScreenState extends State<GamesScreen> {
  List<Map<String, dynamic>> _systems = [];
  bool _loadingSystems = false;
  final Map<String, Uint8List> _logoCache = {};
  final TextEditingController _globalSearchCtrl = TextEditingController();
  String _globalSearch = '';
  List<Map<String, dynamic>> _allGames = [];
  final Map<String, int> _gameCounts = {};
  // Systems that are collections (mario, 2players…): their games duplicate
  // those of the real systems → excluded from global search, the total and
  // the random game (still shown in the grid).
  final Set<String> _collectionSystems = {};
  bool _loadingAllGames = false;
  bool _loadingRandom = false;
  int _filter = 0; // 0 all, 1 favorites, 2 achievements, 3 collections, 4 list of all games
  // Offline library: copy (systems, games, logos) kept on the phone,
  // refreshed on every (re)connection to Batocera and shown read-only when
  // the app is not connected.
  Future<void>? _libraryRefresh;
  DateTime? _snapshotDate;
  DateTime? _lastRefresh;
  bool _loadingSnapshot = false;
  bool _wasConnected = false;
  String? _lastPayload; // raw output of the last script (offline copy)

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = context.read<AppState>();
      state.addListener(_onConnectionChange);
      MachineStore.active.addListener(_onMachineChange);
      _globalSearchCtrl.addListener(_onGlobalSearch);
      _wasConnected = state.isConnected;
      if (state.isConnected) {
        if (_systems.isEmpty) _loadSystems();
      } else {
        _loadSnapshot();
      }
    });
  }

  void _onConnectionChange() {
    if (!mounted) return;
    final connected = context.read<AppState>().isConnected;
    if (connected == _wasConnected) return;
    _wasConnected = connected;
    if (connected) {
      // (Re)connection: back to live data + offline copy refreshed
      final recent = _lastRefresh != null &&
          DateTime.now().difference(_lastRefresh!) < const Duration(minutes: 1);
      if (!_loadingSystems && !(recent && _systems.isNotEmpty)) _loadSystems();
    } else {
      if (_systems.isEmpty || _allGames.isEmpty) _loadSnapshot();
      setState(() {});
    }
  }

  // Another Batocera machine: start again from its own data.
  // Every text change (even while composing) updates the list
  void _onGlobalSearch() {
    final v = _globalSearchCtrl.text;
    if (v == _globalSearch || !mounted) return;
    setState(() => _globalSearch = v);
    if (v.isNotEmpty && _allGames.isEmpty) _loadAllGames();
  }

  void _onMachineChange() {
    if (!mounted) return;
    setState(() {
      _systems = [];
      _allGames = [];
      _collectionSystems.clear();
      _logoCache.clear();
      _gameCounts.clear();
      _snapshotDate = null;
      _lastRefresh = null;
      _lastPayload = null;
    });
    if (context.read<AppState>().isConnected) {
      if (!_loadingSystems) _loadSystems();
    } else {
      _loadSnapshot();
    }
  }

  @override
  void dispose() {
    context.read<AppState>().removeListener(_onConnectionChange);
    MachineStore.active.removeListener(_onMachineChange);
    _globalSearchCtrl.removeListener(_onGlobalSearch);
    _globalSearchCtrl.dispose();
    super.dispose();
  }

  Future<String> _execDirect(String cmd) async {
    try {
      final state = context.read<AppState>();
      // 2>/dev/null bloque la bannière Batocera qui pollue stdout
      final session = await state.ssh.client!.execute('$cmd 2>/dev/null');
      final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await session.done;
      return utf8.decode(bytes, allowMalformed: true).trim();
    } catch (_) { return ''; }
  }

  bool _isValidImage(Uint8List bytes) {
    if (bytes.length < 8) return false;
    if (bytes[0] == 0x89 && bytes[1] == 0x50) return true; // PNG
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) return true; // JPEG
    if (bytes[0] == 0x47 && bytes[1] == 0x49) return true; // GIF
    if (bytes[0] == 0x52 && bytes[1] == 0x49) return true; // WebP
    if (bytes[0] == 0x3C) return true;                      // SVG
    return false;
  }

  bool _isSvg(Uint8List bytes) => bytes.length > 4 && bytes[0] == 0x3C;


  // Convertit un SVG complexe en PNG via rsvg-convert sur Batocera
  Future<Uint8List?> _svgToPng(Uint8List svgBytes, String key, AppState state) async {
    try {
      final tmpSvg = '/tmp/logo_$key.svg';
      final tmpPng = '/tmp/logo_$key.png';
      final dir = await getTemporaryDirectory();
      final localSvg = File('${dir.path}/tmp_svg_$key.svg');
      await localSvg.writeAsBytes(svgBytes);
      await state.ssh.uploadFileFromPath(localSvg.path, tmpSvg);
      await _execDirect('rsvg-convert -w 120 -h 60 "$tmpSvg" -o "$tmpPng" 2>/dev/null');
      final pngBytes = await state.ssh.downloadFile(tmpPng);
      await _execDirect('rm -f "$tmpSvg" "$tmpPng"');
      return pngBytes.length > 100 ? pngBytes : null;
    } catch (_) { return null; }
  }

  /// Gets the remote mtime of a file (in Unix seconds).
  /// Returns -1 if undeterminable.
  Future<int> _remoteMTime(String path) async {
    try {
      // Temporary HTTP server: a simple HEAD request (otherwise an SSH command)
      if (MediaServer.instance.ready) {
        final mt = await MediaServer.instance.lastModified(MediaServer.instance.urlFor(path));
        if (mt > 0) return mt;
      }
      if (!mounted) return -1;
      final state = context.read<AppState>();
      // Direct filesystem path → stat
      if (path.startsWith('/usr/') || path.startsWith('/userdata/') || path.startsWith('/tmp/')) {
        final r = await _execDirect("stat -c %Y ${_shQ(path)} 2>/dev/null");
        return int.tryParse(r.trim()) ?? -1;
      }
      // ES API route → try Last-Modified via curl HEAD
      final url = 'http://127.0.0.1:1234$path';
      final session = await state.ssh.client!.execute('curl -sI --max-time 5 "$url" 2>/dev/null | grep -i "^last-modified" | head -1');
      final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await session.done;
      final header = utf8.decode(bytes, allowMalformed: true).trim().toLowerCase();
      if (header.startsWith('last-modified:')) {
        final dateStr = header.substring(14).trim();
        try {
          final dt = HttpDate.parse(dateStr);
          return dt.millisecondsSinceEpoch ~/ 1000;
        } catch (_) {}
      }
      return -1;
    } catch (_) {
      return -1;
    }
  }

  String _shQ(String s) => "'${s.replaceAll("'", "'\\''")}'";

  Future<Uint8List?> _fetchImage(String path) => _fetchImageInternal(path, validateMtime: true);

  /// Variant without mtime validation: used for system logos, whose paths
  /// can return empty/404 temporarily (ES still loading, theme switching…).
  /// Keep existing cache as long as it's valid in size/format.
  Future<Uint8List?> _fetchImageNoMtime(String path) => _fetchImageInternal(path, validateMtime: false);

  Future<Uint8List?> _fetchImageInternal(String path, {required bool validateMtime}) async {
    try {
      final cacheFolder = await imageCacheDir();
      if (!await cacheFolder.exists()) await cacheFolder.create(recursive: true);
      final key = md5.convert(utf8.encode(path)).toString();
      final cacheFile = File('${cacheFolder.path}/$key');
      final mtimeFile = File('${cacheFolder.path}/$key.mtime');
      // Offline: serve the cache as is (without checking or deleting it)
      if (!mounted) return null;
      if (!context.read<AppState>().isConnected) {
        if (await cacheFile.exists() && await cacheFile.length() > 100) {
          final cached = await cacheFile.readAsBytes();
          if (_isValidImage(cached)) return cached;
        }
        return null;
      }

      // Check cache: size OK AND (if validateMtime) remote mtime == stored mtime
      if (await cacheFile.exists()) {
        final len = await cacheFile.length();
        if (len > 100) {
          final cached = await cacheFile.readAsBytes();
          if (_isValidImage(cached)) {
            if (!validateMtime) {
              // No mtime validation → cache always good as long as it exists
              return cached;
            }
            int storedMtime = -1;
            if (await mtimeFile.exists()) {
              storedMtime = int.tryParse((await mtimeFile.readAsString()).trim()) ?? -1;
            }
            final remoteMtime = await _remoteMTime(path);
            // Cache valid if we have stored mtime AND it matches
            if (remoteMtime > 0 && storedMtime > 0 && remoteMtime == storedMtime) {
              return cached;
            }
            // Cache valid if we have stored mtime AND remote mtime is indeterminable (API route)
            // → trust the cache since we can't verify
            if (remoteMtime == -1 && storedMtime > 0) {
              return cached;
            }
            // Otherwise (no stored mtime OR mtime differs): invalidate and re-download
          }
        }
        // Invalid / stale cache → remove
        try { await cacheFile.delete(); } catch (_) {}
        try { if (await mtimeFile.exists()) await mtimeFile.delete(); } catch (_) {}
      }

      if (!mounted) return null;
      final state = context.read<AppState>();
      Uint8List result;

      if (path.startsWith('/usr/') || path.startsWith('/userdata/')) {
        // Filesystem path → SFTP direct
        result = await state.ssh.downloadFile(path);
      } else {
        // ES API route → temporary HTTP server (fast), otherwise curl over SSH.
        // Always original quality (compression is only for full media caching).
        final viaHttp = await MediaServer.instance.getBytes(MediaServer.instance.esUrl(path));
        if (viaHttp != null) {
          result = viaHttp;
        } else {
          final url = 'http://127.0.0.1:1234$path';
          final session = await state.ssh.client!.execute('curl -s --max-time 8 "$url"');
          final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
          await session.done;
          result = Uint8List.fromList(bytes);
        }
      }

      if (result.length > 100) {
        // Complex SVG (>50KB) → convert to PNG via rsvg-convert
        if (_isSvg(result)) {
          final png = await _svgToPng(result, key, state);
          if (png != null) {
            await cacheFile.writeAsBytes(png);
            // Save mtime for future validation
            if (validateMtime) {
              final mt = await _remoteMTime(path);
              if (mt > 0) await mtimeFile.writeAsString(mt.toString());
            }
            return png;
          }
        }
        if (_isValidImage(result)) {
          await cacheFile.writeAsBytes(result);
          // Save mtime for future validation
          if (validateMtime) {
            final mt = await _remoteMTime(path);
            if (mt > 0) await mtimeFile.writeAsString(mt.toString());
          }
        }
        return result;
      }
      return null;
    } catch (_) { return null; }
  }

  Future<void> _loadSystems() async {
    setState(() => _loadingSystems = true);
    try {
      final raw = await _execDirect('curl -s http://127.0.0.1:1234/systems');
      final list = jsonDecode(raw) as List;
final systems = list
          .map((s) => s as Map<String, dynamic>)
          .where(_keepSystem)
          .toList();
      systems.sort((a, b) => (a['fullname'] ?? '').toString()
          .compareTo((b['fullname'] ?? '').toString()));
      final collections = systems
          .where((s) => s['collection'] == 'true' || s['collection'] == true)
          .map((s) => s['name'].toString())
          .toSet();
      setState(() {
        _systems = systems;
        _collectionSystems
          ..clear()
          ..addAll(collections);
        _loadingSystems = false;
      });
      // Games from the local copy right away (instant search)
      if (_allGames.isEmpty) await _loadSnapshot();
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) _refreshLibrary();
      });
      await _loadLogos(systems);
      _saveSnapshotLogos();
    } catch (_) {
      setState(() => _loadingSystems = false);
    }
  }

  void _computeCountsFromCache() {
    final counts = <String, int>{};
    for (final g in _allGames) {
      final sysName = g['_systemName']?.toString() ?? '';
      if (sysName.isNotEmpty) counts[sysName] = (counts[sysName] ?? 0) + 1;
    }
    if (mounted) {
      setState(() {
      _gameCounts.clear();
      _gameCounts.addAll(counts);
    });
    }
  }

  List<Map<String, dynamic>>? _uniqueCache;
  int? _uniqueKey;

  /// Games from real systems only, one copy per file
  /// (collections reuse the same ROMs). Cached.
  List<Map<String, dynamic>> get _uniqueGames {
    final key = Object.hash(identityHashCode(_allGames), _allGames.length, Object.hashAll(_collectionSystems));
    if (_uniqueCache != null && _uniqueKey == key) return _uniqueCache!;
    final byPath = <String, int>{};
    final out = <Map<String, dynamic>>[];
    for (final g in _allGames) {
      final sys = g['_systemName']?.toString() ?? '';
      if (_collectionSystems.contains(sys)) continue;
      final path = (g['path'] ?? '').toString();
      if (path.isEmpty) { out.add(g); continue; }
      final idx = byPath[path];
      if (idx == null) {
        byPath[path] = out.length;
        out.add(g);
      } else if (path.startsWith('/userdata/roms/$sys/')) {
        out[idx] = g;
      }
    }
    _uniqueKey = key;
    _uniqueCache = out;
    return out;
  }

  /// Systems shown in the grid for the current filter.
  List<Map<String, dynamic>> get _visibleSystems => _filter == 3
      ? _systems.where((s) => _collectionSystems.contains(s['name'])).toList()
      : _systems;

  int get _totalGames => _gameCounts.entries
      .where((e) => !_collectionSystems.contains(e.key))
      .fold(0, (a, e) => a + e.value);

  Future<File> _getCacheFile() async =>
      File('${(await MachineStore.dir('library_offline')).path}/quiz_games.json');

  // ─── Offline library ──────────────────────────────────────────────────────

  static bool _keepSystem(Map<String, dynamic> s) => _keepSys(s);

  Future<Directory> _snapshotDir() async {
    await MachineStore.init();
    return MachineStore.dir('library_offline');
  }

  String _logoKey(String sys) => md5.convert(utf8.encode(sys)).toString();

  Future<void> _loadAllGames() async {
    if (_allGames.isNotEmpty) return;
    if (context.read<AppState>().isConnected) {
      await _loadSnapshot();
      if (_allGames.isEmpty) {
        await _refreshLibrary();
      } else {
        _refreshLibrary();
      }
    } else {
      await _loadSnapshot();
    }
  }

  Future<void> _refreshLibrary() =>
      _libraryRefresh ??= _doRefreshLibrary().whenComplete(() => _libraryRefresh = null);

  /// All games of all systems in ONE command (Python script on Batocera,
  /// gzip + base64 output).
  Future<List<Map<String, dynamic>>?> _fetchLibrary() async {
    try {
      final b64 = base64Encode(utf8.encode(_libraryScript));
      final out = await _execDirect("echo '$b64' | base64 -d | python3 -");
      if (!out.contains('FOC_LIB_B64')) return null;
      // Decoding off the UI thread
      final lib = await compute(_decodeLibraryFull, out);
      if (lib == null) return null;
      _lastPayload = out;
      return (lib['games'] as List).cast<Map<String, dynamic>>();
    } catch (_) {
      return null;
    }
  }

  /// Fallback: one ES API call per system.
  Future<List<Map<String, dynamic>>> _fetchGamesPerSystem() async {
    final all = <Map<String, dynamic>>[];
    for (final sys in List<Map<String, dynamic>>.from(_systems)) {
      if (!mounted) break;
      try {
        final raw = await _execDirect('curl -s http://127.0.0.1:1234/systems/${sys['name']}/games');
        final list = (jsonDecode(raw) as List)
            .map((g) => g as Map<String, dynamic>)
            .where((g) => g['hidden'] != 'true')
            .map((g) => {...g, '_systemName': sys['name'], '_systemFullname': sys['fullname'] ?? sys['name']})
            .toList();
        all.addAll(list);
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 100));
    }
    return all;
  }

  Future<void> _doRefreshLibrary() async {
    if (_allGames.isEmpty && mounted) setState(() => _loadingAllGames = true);
    _lastPayload = null;
    final fromScript = await _fetchLibrary();
    final all = fromScript ?? await _fetchGamesPerSystem();
    if (!mounted) return;
    if (all.isEmpty) {
      // Failure: keep the previous copy
      setState(() => _loadingAllGames = false);
      return;
    }
    if (fromScript == null) {
      all.sort((a, b) => (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString()));
    }
    setState(() {
      _allGames = all;
      _loadingAllGames = false;
    });
    _computeCountsFromCache();
    _lastRefresh = DateTime.now();
    await _saveSnapshot();
  }

  Future<void> _saveSnapshot() async {
    // Keep the raw script output (no costly JSON re-encoding)
    final payload = _lastPayload;
    if (payload == null || _systems.isEmpty || _allGames.isEmpty) return;
    try {
      final dir = await _snapshotDir();
      final now = DateTime.now();
      final tmp = File('${dir.path}/library.json.tmp');
      await tmp.writeAsString('FOC_SNAPSHOT2 ${now.toIso8601String()}\n$payload');
      await tmp.rename('${dir.path}/library.json');
      _snapshotDate = now;
    } catch (_) {}
  }

  Future<void> _saveSnapshotLogos() async {
    try {
      final dir = Directory('${(await _snapshotDir()).path}/logos');
      if (!await dir.exists()) await dir.create(recursive: true);
      for (final e in Map<String, Uint8List>.from(_logoCache).entries) {
        await File('${dir.path}/${_logoKey(e.key)}').writeAsBytes(e.value);
      }
    } catch (_) {}
  }

  Future<void> _loadSnapshot() async {
    if (_loadingSnapshot) return;
    _loadingSnapshot = true;
    final machine = MachineStore.activeId;
    try {
      final dir = await _snapshotDir();
      final f = File('${dir.path}/library.json');
      if (!await f.exists()) return;
      final content = await f.readAsString();
      final data = await compute(_decodeSnapshot, content);
      if (data == null) return;
      final systems = (data['systems'] as List).cast<Map<String, dynamic>>();
      final games = (data['games'] as List).cast<Map<String, dynamic>>();
      final logos = <String, Uint8List>{};
      for (final s in systems) {
        final name = s['name'].toString();
        final lf = File('${dir.path}/logos/${_logoKey(name)}');
        if (await lf.exists()) logos[name] = await lf.readAsBytes();
      }
      if (!mounted || machine != MachineStore.activeId) return;
      // Connection came back meanwhile: live data wins
      // Connected, systems already there: the copy only fills the games list
      // while waiting for the live version (instant search)
      if (context.read<AppState>().isConnected && _systems.isNotEmpty) {
        setState(() {
          if (_allGames.isEmpty) _allGames = games;
          for (final e in logos.entries) {
            _logoCache.putIfAbsent(e.key, () => e.value);
          }
        });
        _computeCountsFromCache();
        return;
      }
      setState(() {
        _systems = systems;
        _collectionSystems
          ..clear()
          ..addAll(systems
              .where((s) => s['collection'] == 'true' || s['collection'] == true)
              .map((s) => s['name'].toString()));
        _allGames = games;
        for (final e in logos.entries) {
          _logoCache.putIfAbsent(e.key, () => e.value);
        }
        _snapshotDate = DateTime.tryParse(data['date']?.toString() ?? '');
      });
      _computeCountsFromCache();
    } catch (_) {
    } finally {
      _loadingSnapshot = false;
      if (mounted && machine != MachineStore.activeId && !context.read<AppState>().isConnected) _loadSnapshot();
    }
  }

  Widget _offlineBanner() {
    final d = _snapshotDate;
    String two(int v) => v.toString().padLeft(2, '0');
    final when = d == null ? '' : ' (${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)})';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
      ),
      child: Row(children: [
        const Icon(Icons.cloud_off_rounded, color: AppColors.warning, size: 16),
        const SizedBox(width: 8),
        Expanded(
          child: Text('Offline: library copy$when, read-only',
              style: const TextStyle(color: AppColors.warning, fontSize: 11.5)),
        ),
        const SizedBox(width: 8),
        const OfflineMachineChip(),
      ]),
    );
  }

  Future<void> _pickRandom() async {
    if (_loadingRandom) return;
    setState(() => _loadingRandom = true);

    if (_allGames.isEmpty) await _loadAllGames();

    if (!mounted || _allGames.isEmpty) {
      setState(() => _loadingRandom = false);
      return;
    }

    final unique = _uniqueGames;
    final pool = unique.isNotEmpty ? unique : _allGames;
    final game = pool[Random().nextInt(pool.length)];
    setState(() => _loadingRandom = false);

    _pushClean(context, MaterialPageRoute(
      builder: (_) => GameDetailScreen(
        game: game,
        fetchImage: _fetchImage,
        systemLogo: _logoCache[game['_systemName']?.toString() ?? ''],
        allGames: _allGames,
      ),
    )).then((_) {
      if (mounted) setState(() {});
    });
  }

  /// Clears only the system logos from the cache (to pick up the current
  /// theme's ones). Game media stays cached: before, the whole image
  /// cache was wiped.
  Future<void> _clearLogoCache() async {
    try {
      final folder = await imageCacheDir();
      for (final sys in _systems) {
        final sysName = sys['name']?.toString() ?? '';
        if (sysName.isEmpty) continue;
        final l = sysName.toLowerCase();
        for (final path in [
          if ((sys['logo']?.toString() ?? '').isNotEmpty) sys['logo'].toString(),
          '/systems/$sysName/logo',
          '/usr/share/emulationstation/themes/es-theme-carbon/art/logos/$l.svg',
          '/usr/share/emulationstation/themes/es-theme-carbon/art/logos/$l.png',
        ]) {
          final key = md5.convert(utf8.encode(path)).toString();
          for (final f in [File('${folder.path}/$key'), File('${folder.path}/$key.mtime')]) {
            try { if (await f.exists()) await f.delete(); } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  bool _logosLoading = false;

  Future<void> _loadLogos(List<Map<String, dynamic>> systems) async {
    // Logos already known (local copy): no new download nor SVG conversion on
    // every connection (the Refresh button clears this cache)
    systems = systems.where((s) => !_logoCache.containsKey(s['name']?.toString() ?? '')).toList();
    if (systems.isEmpty) return;
    if (mounted) setState(() => _logosLoading = true);
    try {
    // Logos grouped: one refresh per batch (before: one per logo, i.e. dozens
    // of grid rebuilds while scrolling)
    const batchSize = 8;
    for (int i = 0; i < systems.length; i += batchSize) {
      if (!mounted) return;
      final batch = systems.skip(i).take(batchSize).toList();
      final found = <String, Uint8List>{};
      await Future.wait(batch.map((sys) async {
        final sysName = sys['name']?.toString() ?? '';
        if (sysName.isEmpty) return;
        final sysNameL = sysName.toLowerCase();

        Future<bool> take(Uint8List? bytes) async {
          if (bytes == null) return false;
          found[sysName] = _isSvgBytes(bytes) ? (await _rasterizeSvg(bytes) ?? bytes) : bytes;
          return true;
        }

        final apiPaths = <String>[
          if ((sys['logo']?.toString() ?? '').isNotEmpty) sys['logo'].toString(),
          '/systems/$sysName/logo',
        ];
        for (final logoPath in apiPaths) {
          if (await take(await _fetchImageNoMtime(logoPath))) return;
        }
        if (_logoCache.containsKey(sysName)) return;
        final fsPaths = <String>[
          '/usr/share/emulationstation/themes/es-theme-carbon/art/logos/$sysNameL.svg',
          '/usr/share/emulationstation/themes/es-theme-carbon/art/logos/$sysNameL.png',
        ];
        for (final logoPath in fsPaths) {
          if (await take(await _fetchImageNoMtime(logoPath))) break;
        }
      }));
      if (mounted && found.isNotEmpty) setState(() => _logoCache.addAll(found));
    }
    } finally {
      if (mounted) setState(() => _logosLoading = false);
    }
  }


  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final accent = Theme.of(context).colorScheme.primary;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            TabHeader(
              title: 'Library',
              subtitle: _gameCounts.isEmpty
                  ? null
                  : '$_uniqueTotal games · ${_systems.where((s) => !_collectionSystems.contains(s['name'])).length} systems',
              actions: [
                if (state.isConnected || _systems.isNotEmpty)
                  HeaderIconButton(
                    icon: Icons.casino_rounded,
                    tooltip: 'Random game',
                    busy: _loadingRandom,
                    onTap: _pickRandom,
                  ),
                HeaderIconButton(
                  icon: Icons.refresh_rounded,
                  tooltip: 'Refresh',
                  busy: _loadingSystems,
                  onTap: state.isConnected ? () async {
                    try { final f = await _getCacheFile(); if (await f.exists()) await f.delete(); } catch (_) {}
                    await _clearLogoCache();
                    setState(() { _allGames = []; _logoCache.clear(); _systems = []; _gameCounts.clear(); });
                    _loadSystems();
                  } : null,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.border),
                ),
                child: TextField(
                  controller: _globalSearchCtrl,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => FocusScope.of(context).unfocus(),
                  style: const TextStyle(color: AppColors.text, fontSize: 13.5),
                  decoration: InputDecoration(
                    hintText: 'Search all games...',
                    hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 13.5),
                    prefixIcon: const Icon(Icons.search_rounded, color: AppColors.textMuted, size: 20),
                    suffixIcon: _globalSearch.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear_rounded, color: AppColors.textMuted, size: 18),
                            onPressed: () { _globalSearchCtrl.clear(); setState(() => _globalSearch = ''); })
                        : null,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                  ),
                ),
              ),
            ),
            // Quick filters
            if (_systems.isNotEmpty)
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  children: [
                    for (final f in <(int, String, IconData?)>[
                      (0, 'All', null),
                      (1, 'Favorites', Icons.star_rounded),
                      (2, 'Achievements', Icons.emoji_events_rounded),
                      if (_collectionSystems.isNotEmpty) (3, 'Collections', Icons.collections_bookmark_rounded),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InfoChip(
                          icon: f.$3,
                          label: f.$2,
                          selected: _filter == f.$1,
                          onTap: () {
                            setState(() => _filter = f.$1);
                            if ((f.$1 == 1 || f.$1 == 2) && _allGames.isEmpty) _loadAllGames();
                          },
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            if (!state.isConnected && _systems.isNotEmpty) _offlineBanner(),
            Expanded(
              child: !state.isConnected && _systems.isEmpty
                  ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.wifi_off_rounded, size: 48, color: Colors.white.withValues(alpha: 0.1)),
                      const SizedBox(height: 12),
                      Text('Not connected', style: Theme.of(context).textTheme.bodyMedium),
                      const SizedBox(height: 6),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 32),
                        child: Text('Connect to Batocera once: the library will stay available offline.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white38, fontSize: 12)),
                      ),
                      const SizedBox(height: 14),
                      const OfflineMachineChip(),
                    ]))
                  : (_globalSearch.isNotEmpty || _filter == 1 || _filter == 2 || _filter == 4)
                      ? _buildGlobalResults(accent)
                  : _loadingSystems && _systems.isEmpty
                      ? const SkeletonGrid()
                      : _systems.isEmpty
                          ? Center(child: ElevatedButton.icon(
                              onPressed: _loadSystems,
                              icon: const Icon(Icons.refresh_rounded),
                              label: const Text('Load systems'),
                            ))
                          : CustomScrollView(slivers: [
                              // "All games" tile (full width)
                              if (_filter == 0)
                                SliverPadding(
                                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                                  sliver: SliverToBoxAdapter(child: _allGamesTile()),
                                ),
                              SliverPadding(
                                padding: EdgeInsets.fromLTRB(16, _filter == 0 ? 0 : 4, 16, 24),
                                sliver: SliverGrid(
                                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 3,
                                    childAspectRatio: 1.05,
                                    crossAxisSpacing: 10,
                                    mainAxisSpacing: 10,
                                  ),
                                  delegate: SliverChildBuilderDelegate(
                                    childCount: _visibleSystems.length,
                                    (_, i) {
                                      final sys = _visibleSystems[i];
                                      final sysName = sys['name'].toString();
                                      return _SystemCard(
                                        key: ValueKey(sysName),
                                        system: sys,
                                        logo: _logoCache[sysName],
                                        accent: accent,
                                        gameCount: _gameCounts[sysName],
                                        logoLoading: _logosLoading,
                                        onTap: () => _pushClean(context, MaterialPageRoute(
                                          builder: (_) => _GamesListScreen(
                                            systemName: sysName,
                                            fullname: sys['fullname'] ?? sysName,
                                            fetchImage: _fetchImage,
                                            execDirect: _execDirect,
                                            systemLogo: _logoCache[sysName],
                                            allGames: _allGames,
                                          ),
                                        )),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ]),
            ),
          ],
        ),
      ),
    );
  }

  /// Game count without collections or duplicates (approximation until the
  /// full list is loaded).
  int get _uniqueTotal => _allGames.isNotEmpty ? _uniqueGames.length : _totalGames;

  void _openAllGames() {
    setState(() => _filter = 4);
    if (_allGames.isEmpty) _loadAllGames();
  }

  Widget _allGamesTile() {
    final ready = _gameCounts.isNotEmpty;
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: AppColors.accent.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(AppColors.accent.withValues(alpha: 0.28), AppColors.surface),
              AppColors.surface,
            ],
          ),
        ),
        child: InkWell(
          onTap: _openAllGames,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 16, 14),
            child: Row(children: [
              IconTile(Icons.apps_rounded, Colors.white, background: AppColors.accent, size: 46, radius: 14, iconSize: 26),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('All games',
                      style: TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
                  SizedBox(height: 2),
                  Text('Excluding collections and duplicates',
                      style: TextStyle(color: AppColors.textSecondary, fontSize: 11.5)),
                ]),
              ),
              if (!ready)
                const SkeletonBox(width: 76, height: 30, radius: 8)
              else
                Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                  Text('$_uniqueTotal',
                      style: const TextStyle(color: AppColors.text, fontSize: 30, fontWeight: FontWeight.w900, height: 1.0)),
                  const Text('games',
                      style: TextStyle(color: AppColors.textSecondary, fontSize: 11.5, fontWeight: FontWeight.w600)),
                ]),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _buildGlobalResults(Color accent) {
    if (_loadingAllGames && _allGames.isEmpty) {
      return const SkeletonList(leading: false);
    }
    final q = _norm(_globalSearch.trim());
    final online = context.read<AppState>().isConnected;
    final results = _uniqueGames.where((g) =>
        _matches(g, q) &&
        (_filter != 1 || g['favorite'] == 'true') &&
        (_filter != 2 || hasCheevos(g))).toList();
    if (_filter == 4) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(children: [
            InfoChip(
              icon: Icons.arrow_back_rounded,
              label: 'Systems',
              onTap: () => setState(() => _filter = 0),
            ),
            const Spacer(),
            Text('${results.length} games',
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ]),
        ),
        Expanded(child: _resultsList(results, accent, online)),
      ]);
    }
    if (results.isEmpty) {
      return Center(child: Text(_globalSearch.isEmpty ? 'No games' : 'No results for "$_globalSearch"',
        style: Theme.of(context).textTheme.bodyMedium));
    }
    return _resultsList(results, accent, online);
  }

  Widget _resultsList(List<Map<String, dynamic>> results, Color accent, bool online) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
      itemCount: results.length,
      itemBuilder: (_, i) {
        final game = results[i];
        final sysFull = game['_systemFullname']?.toString() ?? '';
        final isFav = game['favorite'] == 'true';
        final hasAch = hasCheevos(game);
        return Card(
          margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
          child: InkWell(
            onTap: () => _pushClean(context, MaterialPageRoute(
              builder: (_) => GameDetailScreen(
                game: game,
                fetchImage: _fetchImage,
                systemLogo: _logoCache[game['_systemName']?.toString() ?? ''],
                allGames: _allGames,
                playlist: results,
                index: i,
                logoOf: (g) => _logoCache[g['_systemName']?.toString() ?? ''],
              ),
            )).then((_) {
              if (mounted) setState(() {});
            }),
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _highlightName(game['name']?.toString() ?? '', _norm(_globalSearch.trim()),
                      const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500)),
                  Row(children: [
                    Flexible(
                      child: Text(sysFull, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white38, fontSize: 10)),
                    ),
                    if (isFav) ...[const SizedBox(width: 6), const Icon(Icons.star_rounded, color: AppColors.warning, size: 11)],
                    if (hasAch) ...[const SizedBox(width: 4), const Icon(Icons.emoji_events_rounded, color: AppColors.warning, size: 11)],
                  ]),
                ])),
                GestureDetector(
                  onTap: !online ? null : () async {
                    final running = await _execDirect('curl -s http://127.0.0.1:1234/runningGame');
                    if (running.isNotEmpty && !running.contains('"msg"')) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('Closing current game...', style: TextStyle(color: Colors.white)),
                          backgroundColor: AppColors.surface,
                          behavior: SnackBarBehavior.floating,
                          duration: Duration(seconds: 3),
                        ));
                      }
                      await _execDirect('curl -s http://127.0.0.1:1234/emukill');
                      await Future.delayed(const Duration(seconds: 2));
                    }
                    if (!mounted) return;
                    final state = context.read<AppState>();
                    state.markLaunchingGame(); // block pending finalization during launch
                    final session = await state.ssh.client!.execute("curl -s -X POST http://127.0.0.1:1234/launch -d '${(game['path'] ?? '').toString().replaceAll("'", r"'\''")}'");
                    await session.done;
                  },
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    width: 32, height: 32,
                    decoration: BoxDecoration(color: (online ? accent : Colors.white24).withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
                    child: Icon(Icons.play_arrow_rounded, color: online ? accent : Colors.white24, size: 18),
                  ),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

bool _isSvgBytes(Uint8List bytes) => bytes.isNotEmpty && bytes[0] == 0x3C;

/// SVG logo → PNG image (once, at load time). Drawing the SVG every time a
/// tile appeared made scrolling the systems stutter.
Future<Uint8List?> _rasterizeSvg(Uint8List svg, {double maxW = 360, double maxH = 130}) async {
  try {
    final info = await vg.loadPicture(SvgBytesLoader(svg), null);
    final src = info.size;
    if (src.width <= 0 || src.height <= 0) {
      info.picture.dispose();
      return null;
    }
    final k = min(maxW / src.width, maxH / src.height);
    final w = max(1, (src.width * k).round());
    final h = max(1, (src.height * k).round());
    final rec = ui.PictureRecorder();
    ui.Canvas(rec)
      ..scale(k)
      ..drawPicture(info.picture);
    final pic = rec.endRecording();
    final img = await pic.toImage(w, h);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    pic.dispose();
    info.picture.dispose();
    return data?.buffer.asUint8List();
  } catch (_) {
    return null;
  }
}

// ─── System Card ──────────────────────────────────────────────────────────────

class _SystemCard extends StatelessWidget {
  final Map<String, dynamic> system;
  final Uint8List? logo;
  final VoidCallback onTap;
  final Color accent;
  final int? gameCount;
  final bool logoLoading;

  const _SystemCard({
    super.key,
    required this.system,
    required this.logo,
    required this.onTap,
    required this.accent,
    this.gameCount,
    this.logoLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final name = system['fullname'] ?? system['name'] ?? '';
    final tint = systemTint((system['name'] ?? '').toString());
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color.alphaBlend(tint.withValues(alpha: 0.38), AppColors.surface), AppColors.surface],
            stops: const [0.0, 0.8],
          ),
        ),
        child: InkWell(
          onTap: onTap,
          child: Column(children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
                child: Center(
                  child: logo != null
                      ? (_isSvgBytes(logo!)
                          ? SizedBox(width: 100, height: 36, child: ClipRect(child: SvgPicture.memory(logo!, fit: BoxFit.contain, allowDrawingOutsideViewBox: false)))
                          : Image.memory(logo!, fit: BoxFit.contain, cacheWidth: 360, gaplessPlayback: true, filterQuality: FilterQuality.medium))
                      : logoLoading
                          ? const SkeletonBox(width: 84, height: 30, radius: 8)
                          : Text(
                          name.toString().toUpperCase(),
                          style: const TextStyle(color: AppColors.text, fontSize: 11,
                              fontWeight: FontWeight.w800, letterSpacing: 0.5),
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              ),
            ),
            Container(
              height: 26,
              width: double.infinity,
              color: Colors.black.withValues(alpha: 0.35),
              alignment: Alignment.center,
              child: gameCount == null
                  ? const SkeletonBox(width: 46, height: 10, radius: 5)
                  : Text.rich(
                      TextSpan(children: [
                        TextSpan(text: '$gameCount ',
                            style: const TextStyle(color: UiColors.countText, fontSize: 13, fontWeight: FontWeight.w800)),
                        const TextSpan(text: 'games',
                            style: TextStyle(color: AppColors.textSecondary, fontSize: 11, fontWeight: FontWeight.w500)),
                      ]),
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}

// ─── Liste des jeux ───────────────────────────────────────────────────────────

// Python script run on Batocera: reads one or more gamelist.xml files,
// resolves the <manual>/<map> paths (relative to the system folder) and keeps
// only the files that really exist (size > 0). Key = absolute ROM path.
// A missing/unreadable gamelist is simply skipped.
const String _mediaCheckScript = r'''
import sys, os, json
import xml.etree.ElementTree as ET
def res(base, p):
    p = p.strip()
    if not p:
        return None
    if p.startswith('~/'):
        p = '/userdata/system/' + p[2:]
    if not os.path.isabs(p):
        p = os.path.join(base, p)
    return os.path.normpath(p)
out = {}
for gl in sys.argv[1:]:
    base = os.path.dirname(gl)
    try:
        root = ET.parse(gl).getroot()
    except Exception:
        continue
    for g in root.iter('game'):
        pe = g.find('path')
        if pe is None or not pe.text:
            continue
        flags = ''
        for tag, ch in (('manual', 'm'), ('map', 'p')):
            e = g.find(tag)
            if e is not None and e.text:
                f = res(base, e.text)
                if f and os.path.isfile(f) and os.path.getsize(f) > 0:
                    flags += ch
        if flags:
            rom = res(base, pe.text)
            if rom:
                out[rom] = flags
print('FOC_MEDIA_JSON' + json.dumps(out))
''';

class _GamesListScreen extends StatefulWidget {
  final String systemName;
  final String fullname;
  final Future<Uint8List?> Function(String) fetchImage;
  final Future<String> Function(String) execDirect;
  final Uint8List? systemLogo;
  final List<Map<String, dynamic>>? allGames;

  const _GamesListScreen({
    required this.systemName,
    required this.fullname,
    required this.fetchImage,
    required this.execDirect,
    this.systemLogo,
    this.allGames,
  });

  @override
  State<_GamesListScreen> createState() => _GamesListScreenState();
}

class _GamesListScreenState extends State<_GamesListScreen> {
  List<Map<String, dynamic>> _games = [];
  bool _loading = true;
  // ACTUAL existence of manuals / maps on Batocera (key = absolute ROM path,
  // value = "m" manual and/or "p" map). null = check in progress.
  // Strict rule: no verified file → no icon (even if the check fails).
  Map<String, String>? _mediaFlags;
  // Fallback by file name if the path returned by the API differs slightly.
  Map<String, String> _mediaByName = const {};
  String _search = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(() {
      if (mounted && _searchCtrl.text != _search) setState(() => _search = _searchCtrl.text);
    });
    _loadGames();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadGames() async {
    setState(() => _loading = true);
    // Offline: games from the copy kept on the phone
    if (!context.read<AppState>().isConnected) {
      final games = (widget.allGames ?? const <Map<String, dynamic>>[])
          .where((g) => g['_systemName']?.toString() == widget.systemName)
          .toList();
      games.sort((a, b) => (a['name'] ?? '').toString()
          .compareTo((b['name'] ?? '').toString()));
      setState(() { _games = games; _loading = false; _mediaFlags = const {}; });
      return;
    }
    // Online: show the already-loaded library (local copy) immediately, then
    // refresh live in the background. Right after connecting, the SSH link is
    // busy (library, logos, image server) and the API reply could take ~2 s.
    final cached = (widget.allGames ?? const <Map<String, dynamic>>[])
        .where((g) => g['_systemName']?.toString() == widget.systemName)
        .toList();
    if (cached.isNotEmpty) {
      cached.sort((a, b) => (a['name'] ?? '').toString()
          .compareTo((b['name'] ?? '').toString()));
      setState(() { _games = cached; _loading = false; });
    }
    try {
      final raw = await widget.execDirect(
          'curl -s http://127.0.0.1:1234/systems/${widget.systemName}/games');
      final list = jsonDecode(raw) as List;
      final games = list
          .map((g) => g as Map<String, dynamic>)
          .where((g) => g['hidden'] != 'true')
          .toList();
      games.sort((a, b) => (a['name'] ?? '').toString()
          .compareTo((b['name'] ?? '').toString()));
      if (!mounted) return;
      setState(() { _games = games; _loading = false; });
      _checkMediaFiles();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Checks in ONE command (Python script on Batocera) which manuals and maps
  /// referenced in gamelist.xml really exist on disk.
  Future<void> _checkMediaFiles() async {
    setState(() => _mediaFlags = null);
    // Gamelists to read: the system's own + the REAL system of each game
    // (derived from /userdata/roms/<system>/…). Required for collections
    // (mario, pokemon…) that have no gamelist of their own.
    final gamelists = <String>{'/userdata/roms/${widget.systemName}/gamelist.xml'};
    final sysRe = RegExp(r'^/userdata/roms/([^/]+)/');
    for (final g in _games) {
      final m = sysRe.firstMatch((g['path'] ?? '').toString());
      if (m != null) gamelists.add('/userdata/roms/${m.group(1)}/gamelist.xml');
    }
    final args = gamelists.map((p) => "'${p.replaceAll("'", "'\\''")}'").join(' ');
    final b64 = base64Encode(utf8.encode(_mediaCheckScript));
    final out = await widget.execDirect(
        "echo '$b64' | base64 -d | python3 - $args");
    if (!mounted) return;
    final i = out.indexOf('FOC_MEDIA_JSON');
    Map<String, String>? flags;
    if (i >= 0) {
      try {
        final data = jsonDecode(out.substring(i + 'FOC_MEDIA_JSON'.length).trim())
            as Map<String, dynamic>;
        flags = data.map((k, v) => MapEntry(k, v.toString()));
      } catch (_) {}
    }
    final byName = <String, String>{
      for (final e in (flags ?? const <String, String>{}).entries)
        e.key.split('/').last: e.value,
    };
    setState(() {
      _mediaFlags = flags ?? const {};
      _mediaByName = byName;
    });
  }

  // Real system (its ROMs live in /userdata/roms/<name>/), not a collection
  bool get _isRealSystem =>
      _games.isEmpty ||
      _games.any((g) => (g['path'] ?? '').toString().startsWith('/userdata/roms/${widget.systemName}/'));

  bool _hasMedia(Map<String, dynamic> game, String tag, String flag) {
    if ((game[tag] ?? '').toString().isEmpty) return false;
    final flags = _mediaFlags;
    if (flags == null) return false;
    final path = (game['path'] ?? '').toString();
    final f = flags[path] ?? _mediaByName[path.split('/').last] ?? '';
    return f.contains(flag);
  }

  Future<void> _launchGame(String path) async {
    try {
      final running = await widget.execDirect('curl -s http://127.0.0.1:1234/runningGame');
      if (running.isNotEmpty && !running.contains('"msg"')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Closing current game...', style: TextStyle(color: Colors.white)),
            backgroundColor: AppColors.surface,
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 3),
          ));
        }
        await widget.execDirect('curl -s http://127.0.0.1:1234/emukill');
        await Future.delayed(const Duration(seconds: 2));
      }
      // Utilise client SSH direct pour éviter les problèmes de quoting
      if (!mounted) return;
      final state = context.read<AppState>();
      state.markLaunchingGame(); // block pending finalization during launch
      final session = await state.ssh.client!.execute("curl -s -X POST http://127.0.0.1:1234/launch -d '${path.replaceAll("'", r"'\''")}'");
      await session.done;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Launching game...', style: TextStyle(color: Colors.white)),
        backgroundColor: AppColors.surface,
        behavior: SnackBarBehavior.floating,
      ));
      }
    } catch (_) {}
  }

  List<Map<String, dynamic>> get _filtered {
    if (_search.isEmpty) return _games;
    final q = _norm(_search.trim());
    return _games.where((g) => _matches(g, q)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final online = context.watch<AppState>().isConnected;
    final games = _filtered;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Shifted right of the menu button (drawn by HomeScreen)
            Padding(
              padding: const EdgeInsets.fromLTRB(64, 10, 16, 0),
              child: Row(children: [
                HeaderIconButton(
                  icon: Icons.arrow_back_rounded,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(widget.fullname,
                    style: const TextStyle(color: AppColors.text, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.3),
                    overflow: TextOverflow.ellipsis)),
                // Whole-system advanced options (not for collections)
                if (online && _isRealSystem && _games.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  HeaderIconButton(
                    icon: Icons.image_search_rounded,
                    tooltip: 'Missing media',
                    onTap: () async {
                      await showMissingMedia(context,
                          system: widget.systemName, fullname: widget.fullname, games: _games);
                      if (mounted) setState(() {});
                    },
                  ),
                ],
                if (online && _isRealSystem) ...[
                  const SizedBox(width: 8),
                  HeaderIconButton(
                    icon: Icons.tune_rounded,
                    tooltip: 'Advanced system options',
                    onTap: () => showGameOptions(context,
                        ssh: context.read<AppState>().ssh,
                        system: widget.systemName,
                        romPath: '',
                        name: widget.fullname),
                  ),
                ],
                const SizedBox(width: 8),
                HeaderIconButton(icon: Icons.refresh_rounded, busy: _loading, onTap: _loadGames),
              ]),
            ),
            if (_games.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TextField(
                    controller: _searchCtrl,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => FocusScope.of(context).unfocus(),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'Search...',
                      hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
                      prefixIcon: const Icon(Icons.search_rounded, color: Colors.white38, size: 18),
                      suffixIcon: _search.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, color: Colors.white38, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _search = '');
                              })
                          : null,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading && _games.isEmpty
                  ? const SkeletonList(leading: false)
                  : games.isEmpty
                      ? Center(child: Text(
                          _search.isNotEmpty ? 'No results' : 'No games',
                          style: Theme.of(context).textTheme.bodyMedium))
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                          itemCount: games.length,
                          itemBuilder: (_, i) {
                            final game = games[i];
                            final name = game['name']?.toString() ?? '';
                            final isFav = game['favorite'] == 'true';
                            final hasAchievements = hasCheevos(game);
                            final playcount = int.tryParse(
                                game['playcount']?.toString() ?? '0') ?? 0;
                            return Card(
                              margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
                              child: InkWell(
                                onTap: () {
                                  // Inject _systemName once on the original map so
                                  // mutations in GameDetailScreen propagate back
                                  // to our cached _games list (same reference).
                                  for (final g in games) {
                                    g['_systemName'] = widget.systemName;
                                  }
                                  _pushClean(context, 
                                    MaterialPageRoute(
                                      builder: (_) => GameDetailScreen(
                                        game: game,
                                        fetchImage: widget.fetchImage,
                                        systemLogo: widget.systemLogo,
                                        allGames: widget.allGames,
                                        playlist: games,
                                        index: i,
                                        logoOf: (_) => widget.systemLogo,
                                      ),
                                    ),
                                  ).then((_) {
                                    // Detail screen popped → rebuild list to
                                    // reflect any metadata edits.
                                    if (mounted) setState(() {});
                                  });
                                },
                                borderRadius: BorderRadius.circular(16),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 10),
                                  child: Row(children: [
                                    Expanded(child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        _highlightName(name, _norm(_search.trim()),
                                            const TextStyle(
                                                color: Colors.white, fontSize: 14,
                                                fontWeight: FontWeight.w500)),
                                        Row(children: [
                                            if (isFav) ...[
                                              const Icon(Icons.star_rounded, color: AppColors.warning, size: 11),
                                              const SizedBox(width: 3),
                                            ],
                                            if (hasAchievements) ...[
                                              const Icon(Icons.emoji_events_rounded, color: AppColors.warning, size: 11),
                                              const SizedBox(width: 3),
                                            ],
                                            if (_hasMedia(game, 'manual', 'm')) ...[
                                              const Icon(Icons.menu_book_rounded, color: Colors.blueAccent, size: 11),
                                              const SizedBox(width: 3),
                                            ],
                                            if (_hasMedia(game, 'map', 'p')) ...[
                                              const Icon(Icons.map_rounded, color: AppColors.success, size: 11),
                                              const SizedBox(width: 3),
                                            ],
                                            if (playcount > 0)
                                              Text('Played $playcount times',
                                                  style: const TextStyle(color: Colors.white24, fontSize: 10)),
                                          ]),
                                      ],
                                    )),
                                    GestureDetector(
                                      onTap: online ? () => _launchGame(game['path'] ?? '') : null,
                                      behavior: HitTestBehavior.opaque,
                                      child: Container(
                                        width: 32, height: 32,
                                        decoration: BoxDecoration(
                                          color: (online ? accent : Colors.white24).withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        child: Icon(Icons.play_arrow_rounded,
                                            color: online ? accent : Colors.white24, size: 18),
                                      ),
                                    ),
                                  ]),
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
