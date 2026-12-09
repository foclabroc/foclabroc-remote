import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import '../models/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/ui_kit.dart';
import 'retro_recap_screen.dart';
import '../utils/cheevos.dart';
import 'game_detail_screen.dart';
import '../services/machine_store.dart';
import '../services/media_server.dart';
import '../widgets/machine_picker.dart';

/// Historique des parties : derniers jeux lancés, tous systèmes confondus,
/// avec date, nombre de parties et temps de jeu (lastplayed / playcount /
/// gametime du gamelist, lus par l'API d'EmulationStation).
class HistoryScreen extends StatefulWidget {
  /// Récupération des images (celle de la Bibliothèque, avec son cache) ;
  /// si absente, l'écran télécharge lui-même.
  final Future<Uint8List?> Function(String)? fetchImage;
  final Map<String, Uint8List> systemLogos;
  final List<Map<String, dynamic>>? allGames;
  /// Onglet du menu latéral (en-tête comme les autres onglets, pas d'AppBar)
  final bool asTab;

  const HistoryScreen({
    super.key,
    this.fetchImage,
    this.systemLogos = const {},
    this.allGames,
    this.asTab = false,
  });

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

/// Lit tous les systèmes en UNE commande SSH (le script tourne sur Batocera
/// et interroge l'API locale d'ES) : seuls les jeux déjà lancés reviennent.
const _historyScript = r'''
import json, urllib.request, urllib.parse
from concurrent.futures import ThreadPoolExecutor
def get(p):
    with urllib.request.urlopen('http://127.0.0.1:1234' + p, timeout=15) as r:
        return json.loads(r.read().decode('utf-8', 'replace'))
systems = [s for s in get('/systems')
           if not (s.get('visible') != 'true' or s.get('collection') == 'true' or s.get('groupsystem') == 'true' or s.get('gamesystem') == 'false')]
def played(g):
    lp = str(g.get('lastplayed', ''))
    return len(lp) >= 15 and lp[:8].isdigit() and g.get('hidden') != 'true'
def games_of(s):
    try:
        return s, [g for g in get('/systems/%s/games' % urllib.parse.quote(s['name'])) if played(g)]
    except Exception:
        return s, []
out = []
# 3 systèmes lus à la fois (EmulationStation n'aime pas davantage)
with ThreadPoolExecutor(3) as ex:
    results = list(ex.map(games_of, systems))
for s, games in results:
    for g in games:
        g['_systemName'] = s['name']
        g['_systemFullname'] = s.get('fullname') or s['name']
        out.append(g)
out.sort(key=lambda g: g['lastplayed'], reverse=True)
print(json.dumps(out[:200]))
''';

class _HistoryScreenState extends State<HistoryScreen> {
  List<Map<String, dynamic>> _games = [];
  bool _loading = false;
  String? _error;
  String _filter = ''; // système filtré ('' = tous)
  bool _byTime = false; // liste classée par temps de jeu
  final Map<String, Uint8List> _logos = {}; // logos chargés par cet écran

  Future<Uint8List?> _fetch(String path) async {
    if (widget.fetchImage != null) return widget.fetchImage!(path);
    final ssh = context.read<AppState>().ssh;
    try {
      if (path.startsWith('/userdata/') || path.startsWith('/usr/')) {
        return await ssh.downloadFile(path);
      }
      if (!path.startsWith('http')) {
        final b = await MediaServer.instance.getBytes(MediaServer.instance.esUrl(path));
        if (b != null && b.length > 100) return b;
      }
      final client = ssh.client;
      if (client == null) return null;
      final url = path.startsWith('http') ? path : 'http://127.0.0.1:1234$path';
      final s = await client.execute("curl -s --max-time 8 '${url.replaceAll("'", '')}'");
      final b = await s.stdout.fold<List<int>>([], (a, x) => a..addAll(x));
      await s.done;
      return b.length > 100 ? Uint8List.fromList(b) : null;
    } catch (_) {
      return null;
    }
  }

  /// Logos des systèmes présents dans l'historique (si la Bibliothèque ne
  /// les a pas déjà fournis)
  Future<void> _loadLogos() async {
    final names = {for (final g in _games) g['_systemName'].toString()};
    for (final n in names) {
      if (!mounted) return;
      if (widget.systemLogos.containsKey(n) || _logos.containsKey(n)) continue;
      final b = await _fetch('/systems/$n/logo');
      if (b != null && mounted) {
        setState(() => _logos[n] = b);
        _saveLogo(n, b);
      }
    }
  }

  // ─── Copie hors ligne de l'historique ───
  DateTime? _cacheDate;
  bool _cacheTried = false;

  Future<Directory> _cacheDir() async {
    await MachineStore.init();
    return MachineStore.dir('history_offline');
  }

  String _logoFile(String sys) => base64Url.encode(utf8.encode(sys));

  Future<void> _saveCache(String json) async {
    try {
      final dir = await _cacheDir();
      final now = DateTime.now();
      await File('${dir.path}/history.json').writeAsString('${now.toIso8601String()}\n$json');
      _cacheDate = now;
    } catch (_) {}
  }

  Future<void> _saveLogo(String sys, Uint8List bytes) async {
    try {
      final dir = Directory('${(await _cacheDir()).path}/logos');
      if (!await dir.exists()) await dir.create(recursive: true);
      await File('${dir.path}/${_logoFile(sys)}').writeAsBytes(bytes);
    } catch (_) {}
  }

  Future<void> _loadCache() async {
    final machine = MachineStore.activeId;
    try {
      final dir = await _cacheDir();
      final f = File('${dir.path}/history.json');
      if (!await f.exists()) return;
      final content = await f.readAsString();
      final nl = content.indexOf('\n');
      final list = (jsonDecode(content.substring(nl + 1)) as List).cast<Map<String, dynamic>>();
      final logos = <String, Uint8List>{};
      for (final n in {for (final g in list) g['_systemName'].toString()}) {
        final lf = File('${dir.path}/logos/${_logoFile(n)}');
        if (await lf.exists()) logos[n] = await lf.readAsBytes();
      }
      // Connecté : la copie sert seulement en attendant la version à jour
      if (!mounted || machine != MachineStore.activeId) return;
      if (context.read<AppState>().isConnected && _games.isNotEmpty) return;
      setState(() {
        _games = list;
        _error = null;
        _cacheDate = DateTime.tryParse(content.substring(0, nl));
        for (final e in logos.entries) {
          _logos.putIfAbsent(e.key, () => e.value);
        }
      });
    } catch (_) {}
  }

  Widget _offlineBanner() {
    final d = _cacheDate;
    final when = d == null ? '' : ' (${_two(d.day)}/${_two(d.month)} ${_two(d.hour)}:${_two(d.minute)})';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 4),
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
          child: Text('Hors ligne : historique enregistré$when',
              style: const TextStyle(color: AppColors.warning, fontSize: 11.5)),
        ),
        const SizedBox(width: 8),
        const OfflineMachineChip(),
      ]),
    );
  }

  bool _wasConnected = false;

  @override
  void initState() {
    super.initState();
    MachineStore.active.addListener(_onMachineChange);
  }

  @override
  void dispose() {
    MachineStore.active.removeListener(_onMachineChange);
    super.dispose();
  }

  // Autre machine Batocera : on repart de ses propres données.
  void _onMachineChange() {
    if (!mounted) return;
    setState(() {
      _games = [];
      _logos.clear();
      _filter = '';
      _cacheDate = null;
      _error = null;
    });
    if (context.read<AppState>().isConnected) {
      _load();
    } else {
      _loadCache();
    }
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    if (!state.isConnected || state.ssh.client == null) {
      setState(() { _loading = false; _error = _games.isEmpty ? 'Non connecté' : null; });
      if (_games.isEmpty) _loadCache();
      return;
    }
    setState(() { _loading = true; _error = null; });
    if (_games.isEmpty) _loadCache();
    try {
      final b64 = base64.encode(utf8.encode(_historyScript));
      final session = await state.ssh.client!
          .execute('echo $b64 | base64 -d | python3 - 2>/dev/null');
      final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await session.done;
      final raw = utf8.decode(bytes, allowMalformed: true).trim();
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() { _games = list; _loading = false; _cacheDate = null; });
      _saveCache(raw);
      _loadLogos();
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = _games.isEmpty ? 'Impossible de lire l\'historique (EmulationStation ne répond pas ?).' : null; });
    }
  }

  // ES : « 20261205T143000 » (heure locale de Batocera)
  static DateTime? _parse(String? v) {
    if (v == null || v.length < 15) return null;
    try {
      return DateTime(
        int.parse(v.substring(0, 4)), int.parse(v.substring(4, 6)), int.parse(v.substring(6, 8)),
        int.parse(v.substring(9, 11)), int.parse(v.substring(11, 13)), int.parse(v.substring(13, 15)),
      );
    } catch (_) {
      return null;
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  String _dayLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) return 'Aujourd\'hui';
    if (diff == 1) return 'Hier';
    if (diff < 7) return 'Cette semaine';
    if (diff < 30) return 'Ce mois-ci';
    if (d.year == now.year) return 'Plus tôt cette année';
    return '${d.year}';
  }

  String _ago(DateTime d) {
    final m = DateTime.now().difference(d).inMinutes;
    if (m < 1) return 'À l\'instant';
    if (m < 60) return 'il y a $m min';
    final h = m ~/ 60;
    if (h < 24) return 'il y a $h h';
    return '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';
  }

  static String _duration(int secs) {
    if (secs <= 0) return '';
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    if (h == 0) return '$m min';
    return '$h h ${_two(m)}';
  }

  Future<void> _launch(Map<String, dynamic> game) async {
    final state = context.read<AppState>();
    final client = state.ssh.client;
    if (client == null) return;
    final messenger = ScaffoldMessenger.of(context);
    Future<String> run(String cmd) async {
      final s = await client.execute(cmd);
      final b = await s.stdout.fold<List<int>>([], (a, x) => a..addAll(x));
      await s.done;
      return utf8.decode(b, allowMalformed: true);
    }
    final running = await run('curl -s http://127.0.0.1:1234/runningGame');
    if (running.isNotEmpty && !running.contains('"msg"')) {
      messenger.showSnackBar(const SnackBar(content: Text('Fermeture du jeu en cours...')));
      await run('curl -s http://127.0.0.1:1234/emukill');
      await Future.delayed(const Duration(seconds: 2));
    }
    state.markLaunchingGame(); // bloque la finalisation des pending pendant le launch
    final path = (game['path'] ?? '').toString().replaceAll("'", r"'\''");
    await run("curl -s -X POST http://127.0.0.1:1234/launch -d '$path'");
    messenger.showSnackBar(SnackBar(content: Text('Lancement : ${game['name'] ?? ''}')));
  }

  @override
  Widget build(BuildContext context) {
    // Chargement à chaque (re)connexion : l'onglet existe dès le démarrage,
    // souvent avant que la connexion SSH soit établie
    final connected = context.select<AppState, bool>((s) => s.isConnected);
    if (connected && !_wasConnected) {
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _load(); });
    }
    _wasConnected = connected;
    if (!connected && _games.isEmpty && !_cacheTried) {
      _cacheTried = true;
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _loadCache(); });
    }
    final systems = <String, String>{};
    for (final g in _games) {
      systems[g['_systemName'].toString()] = g['_systemFullname'].toString();
    }
    final shown = _filter.isEmpty
        ? _games
        : _games.where((g) => g['_systemName'] == _filter).toList();

    // Totaux de la sélection
    final totalTime = shown.fold<int>(0, (s, g) => s + (int.tryParse('${g['gametime'] ?? 0}') ?? 0));
    final weekAgo = DateTime.now().subtract(const Duration(days: 7));
    final weekCount = shown.where((g) {
      final d = _parse(g['lastplayed']?.toString());
      return d != null && d.isAfter(weekAgo);
    }).length;
    // Par système : (clé, temps de jeu, nombre de jeux) — le Top = le plus de temps
    final perSystem = <String, (String, int, int)>{};
    for (final g in shown) {
      final n = (g['_systemFullname'] ?? g['_systemName'] ?? '').toString();
      final t = int.tryParse('${g['gametime'] ?? 0}') ?? 0;
      final cur = perSystem[n];
      perSystem[n] = (g['_systemName'].toString(), (cur?.$2 ?? 0) + t, (cur?.$3 ?? 0) + 1);
    }
    var topSystem = '';
    var topTime = 0;
    perSystem.forEach((k, v) {
      if (v.$2 > topTime) { topSystem = k; topTime = v.$2; }
    });

    final content = !connected && _games.isEmpty
        ? _empty(Icons.link_off_rounded, 'Non connecté')
        : _loading && _games.isEmpty
          ? const SkeletonList()
          : _error != null
              ? _empty(Icons.error_outline_rounded, _error!)
              : _games.isEmpty
                  ? _empty(Icons.history_rounded, 'Aucune partie enregistrée pour le moment.')
                  : Column(children: [
                      if (!connected) _offlineBanner(),
                      // Filtre par système
                      SizedBox(
                        height: 48,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                          children: [
                            _filterChip('', 'Tous'),
                            for (final e in systems.entries) _filterChip(e.key, e.value),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Row(children: [
                          Expanded(child: MiniStat(label: '7 derniers jours', value: '$weekCount', sub: 'jeux')),
                          const SizedBox(width: 8),
                          Expanded(
                            child: MiniStat(
                              label: 'Temps de jeu',
                              value: totalTime > 0 ? _duration(totalTime) : '—',
                              sub: _byTime ? 'classés par temps' : 'au total · trier',
                              active: _byTime,
                              onTap: () => setState(() => _byTime = !_byTime),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: MiniStat(
                              label: 'Top',
                              value: topSystem.isEmpty ? '—' : topSystem,
                              sub: topTime > 0 ? _duration(topTime) : null,
                              onTap: perSystem.isEmpty ? null : () => _showSystemRanking(perSystem),
                            ),
                          ),
                        ]),
                      ),
                      Expanded(child: _byTime ? _timeList(shown) : _list(shown)),
                    ]);

    if (widget.asTab) {
      // Onglet : en-tête comme la Bibliothèque (place pour le bouton menu)
      return Scaffold(
        body: SafeArea(
          child: Column(children: [
            TabHeader(
              title: 'Historique',
              subtitle: 'Parties récentes',
              actions: [
                HeaderIconButton(
                  icon: Icons.auto_awesome_rounded,
                  color: AppColors.warning,
                  tooltip: 'Bilan rétro',
                  onTap: _games.isEmpty ? null : _openRecap,
                ),
                HeaderIconButton(icon: Icons.refresh_rounded, busy: _loading, onTap: _load, tooltip: 'Actualiser'),
              ],
            ),
            Expanded(child: content),
          ]),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Historique des parties'),
        actions: [
          IconButton(
            tooltip: 'Bilan rétro',
            onPressed: _games.isEmpty ? null : _openRecap,
            icon: const Icon(Icons.auto_awesome_rounded, color: AppColors.warning),
          ),
          IconButton(
            tooltip: 'Actualiser',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: content,
    );
  }

  Widget _filterChip(String key, String label) {
    final selected = _filter == key;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Center(
        child: InfoChip(label: label, selected: selected, onTap: () => setState(() => _filter = key)),
      ),
    );
  }

  void _openRecap() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => RetroRecapScreen(
        games: _games,
        logos: {..._logos, ...widget.systemLogos},
      ),
    ));
  }

  /// Jeux classés par temps de jeu (le plus joué en premier).
  Widget _timeList(List<Map<String, dynamic>> games) {
    int t(Map<String, dynamic> g) => int.tryParse('${g['gametime'] ?? 0}') ?? 0;
    final sorted = games.where((g) => t(g) > 0).toList()..sort((a, b) => t(b).compareTo(t(a)));
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      children: [
        SectionLabel('Classement par temps de jeu',
            icon: Icons.timer_rounded,
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
            trailing: SectionAction('Par date', onTap: () => setState(() => _byTime = false))),
        if (sorted.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Aucun temps de jeu enregistré.',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
          )
        else
          GroupCard(children: [
            for (final g in sorted) _tile(g, _parse(g['lastplayed']?.toString()), sorted),
          ]),
      ],
    );
  }

  /// Classement des systèmes par temps de jeu ; un appui filtre sur ce système.
  void _showSystemRanking(Map<String, (String, int, int)> perSystem) {
    final entries = perSystem.entries.toList()..sort((a, b) => b.value.$2.compareTo(a.value.$2));
    final maxTime = entries.isEmpty ? 1 : (entries.first.value.$2 == 0 ? 1 : entries.first.value.$2);
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        minChildSize: 0.3,
        maxChildSize: 0.92,
        builder: (_, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Center(
              child: Container(width: 36, height: 4,
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2))),
            ),
            const SizedBox(height: 14),
            const Text('Systèmes par temps de jeu',
                style: TextStyle(color: AppColors.text, fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            for (var i = 0; i < entries.length; i++)
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  Navigator.of(ctx).pop();
                  setState(() { _filter = entries[i].value.$1; _byTime = true; });
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      SizedBox(
                        width: 26,
                        child: Text('${i + 1}',
                            style: TextStyle(
                                color: i == 0 ? AppColors.warning : AppColors.textMuted,
                                fontSize: 13, fontWeight: FontWeight.w800)),
                      ),
                      Expanded(
                        child: Text(entries[i].key,
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w600)),
                      ),
                      Text(entries[i].value.$2 > 0 ? _duration(entries[i].value.$2) : '—',
                          style: const TextStyle(color: AppColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
                    ]),
                    Padding(
                      padding: const EdgeInsets.only(left: 26, top: 5),
                      child: Row(children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: entries[i].value.$2 / maxTime,
                              minHeight: 5,
                              color: i == 0 ? AppColors.warning : UiColors.info,
                              backgroundColor: Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text('${entries[i].value.$3} jeux',
                            style: const TextStyle(color: AppColors.textMuted, fontSize: 11)),
                      ]),
                    ),
                  ]),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _list(List<Map<String, dynamic>> games) {
    // Regroupe les jeux par période, chaque période dans une carte
    final rows = <Widget>[];
    String? lastLabel;
    var group = <Widget>[];
    void flush() {
      if (group.isNotEmpty) rows.add(GroupCard(children: group));
      group = <Widget>[];
    }
    for (final g in games) {
      final d = _parse(g['lastplayed']?.toString());
      final label = d == null ? '' : _dayLabel(d);
      if (label != lastLabel) {
        flush();
        rows.add(SectionLabel(label, padding: const EdgeInsets.fromLTRB(4, 16, 4, 8)));
        lastLabel = label;
      }
      group.add(_tile(g, d, games));
    }
    flush();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        children: rows,
      ),
    );
  }

  Widget _tile(Map<String, dynamic> game, DateTime? played, List<Map<String, dynamic>> playlist) {
    final sys = game['_systemName']?.toString() ?? '';
    final logo = widget.systemLogos[sys] ?? _logos[sys];
    final count = int.tryParse('${game['playcount'] ?? 0}') ?? 0;
    final time = _duration(int.tryParse('${game['gametime'] ?? 0}') ?? 0);
    final details = [
      if (played != null) _ago(played),
      if (time.isNotEmpty) time,
    ].join(' · ');
    final tint = systemTint(sys);

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => GameDetailScreen(
          game: game,
          fetchImage: _fetch,
          systemLogo: logo,
          allGames: widget.allGames,
          playlist: playlist,
          index: playlist.indexWhere((g) => identical(g, game)),
          logoOf: (g) {
            final s = g['_systemName']?.toString() ?? '';
            return widget.systemLogos[s] ?? _logos[s];
          },
        ),
      )),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
        child: Row(children: [
          // Logo du système sur sa couleur
          Container(
            width: 52, height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.alphaBlend(tint.withValues(alpha: 0.45), AppColors.surfaceHigh), AppColors.surfaceHigh],
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.all(5),
            child: logo == null
                ? Text(game['_systemFullname']?.toString() ?? sys,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 9, fontWeight: FontWeight.w700))
                : (logo.isNotEmpty && logo[0] == 0x3C
                    ? SvgPicture.memory(logo, fit: BoxFit.contain)
                    : Image.memory(logo, fit: BoxFit.contain)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(game['name']?.toString() ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w700, height: 1.25)),
                ),
                if (game['favorite'] == 'true') ...[
                  const SizedBox(width: 5),
                  const Icon(Icons.star_rounded, size: 13, color: AppColors.warning),
                ],
                if (hasCheevos(game)) ...[
                  const SizedBox(width: 3),
                  const Icon(Icons.emoji_events_rounded, size: 13, color: AppColors.warning),
                ],
              ]),
              const SizedBox(height: 3),
              Text(game['_systemFullname']?.toString() ?? sys,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
              if (details.isNotEmpty)
                Text(details,
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 11.5)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
            if (count > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text('×$count', style: const TextStyle(color: AppColors.textMuted, fontSize: 11, fontWeight: FontWeight.w600)),
              ),
            Tooltip(
              message: 'Jouer',
              child: PlayButton(onTap: context.read<AppState>().isConnected ? () => _launch(game) : null),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _empty(IconData icon, String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 44, color: AppColors.textMuted),
            const SizedBox(height: 12),
            Text(text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 14, height: 1.4)),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Actualiser'),
            ),
            if (!context.read<AppState>().isConnected) ...[
              const SizedBox(height: 14),
              const OfflineMachineChip(),
            ],
          ]),
        ),
      );
}
