import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import '../models/app_state.dart';
import '../theme/app_theme.dart';
import '../utils/cheevos.dart';
import 'game_detail_screen.dart';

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
def get(p):
    with urllib.request.urlopen('http://127.0.0.1:1234' + p, timeout=15) as r:
        return json.loads(r.read().decode('utf-8', 'replace'))
out = []
for s in get('/systems'):
    if s.get('visible') != 'true' or s.get('collection') == 'true' \
            or s.get('groupsystem') == 'true' or s.get('gamesystem') == 'false':
        continue
    try:
        games = get('/systems/%s/games' % urllib.parse.quote(s['name']))
    except Exception:
        continue
    for g in games:
        lp = str(g.get('lastplayed', ''))
        if len(lp) >= 15 and lp[:8].isdigit() and g.get('hidden') != 'true':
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
  final Map<String, Uint8List> _logos = {}; // logos chargés par cet écran

  Future<Uint8List?> _fetch(String path) async {
    if (widget.fetchImage != null) return widget.fetchImage!(path);
    final ssh = context.read<AppState>().ssh;
    try {
      if (path.startsWith('/userdata/') || path.startsWith('/usr/')) {
        return await ssh.downloadFile(path);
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
      if (b != null && mounted) setState(() => _logos[n] = b);
    }
  }

  bool _wasConnected = false;

  Future<void> _load() async {
    final state = context.read<AppState>();
    if (!state.isConnected || state.ssh.client == null) {
      setState(() { _loading = false; _error = 'Non connecté'; });
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final b64 = base64.encode(utf8.encode(_historyScript));
      final session = await state.ssh.client!
          .execute('echo $b64 | base64 -d | python3 - 2>/dev/null');
      final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await session.done;
      final list = (jsonDecode(utf8.decode(bytes, allowMalformed: true).trim()) as List)
          .cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() { _games = list; _loading = false; });
      _loadLogos();
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = 'Impossible de lire l\'historique (EmulationStation ne répond pas ?).'; });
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
    final systems = <String, String>{};
    for (final g in _games) {
      systems[g['_systemName'].toString()] = g['_systemFullname'].toString();
    }
    final shown = _filter.isEmpty
        ? _games
        : _games.where((g) => g['_systemName'] == _filter).toList();

    // Totaux de la sélection
    final totalTime = shown.fold<int>(0, (s, g) => s + (int.tryParse('${g['gametime'] ?? 0}') ?? 0));

    final content = !connected && _games.isEmpty
        ? _empty(Icons.link_off_rounded, 'Non connecté')
        : _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? _empty(Icons.error_outline_rounded, _error!)
              : _games.isEmpty
                  ? _empty(Icons.history_rounded, 'Aucune partie enregistrée pour le moment.')
                  : Column(children: [
                      // Filtre par système
                      SizedBox(
                        height: 48,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                          children: [
                            _filterChip('', 'Tous'),
                            for (final e in systems.entries) _filterChip(e.key, e.value),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                        child: Row(children: [
                          Text('${shown.length} jeux',
                              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
                          if (totalTime > 0) ...[
                            const Text('  ·  ', style: TextStyle(color: AppColors.textMuted)),
                            const Icon(Icons.timer_outlined, size: 14, color: AppColors.textMuted),
                            const SizedBox(width: 4),
                            Text(_duration(totalTime),
                                style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
                          ],
                        ]),
                      ),
                      Expanded(child: _list(shown)),
                    ]);

    if (widget.asTab) {
      // Onglet : en-tête comme la Bibliothèque (place pour le bouton menu)
      return Scaffold(
        body: SafeArea(
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(64, 8, 12, 0),
              child: Row(children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text('Historique', style: Theme.of(context).textTheme.headlineMedium),
                  ),
                ),
                IconButton(
                  tooltip: 'Actualiser',
                  onPressed: _loading ? null : _load,
                  icon: const Icon(Icons.refresh_rounded, color: Colors.white54),
                ),
              ]),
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
      child: ChoiceChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => setState(() => _filter = key),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  Widget _list(List<Map<String, dynamic>> games) {
    // Construit la liste avec un en-tête à chaque changement de période
    final rows = <Widget>[];
    String? lastLabel;
    for (final g in games) {
      final d = _parse(g['lastplayed']?.toString());
      final label = d == null ? '' : _dayLabel(d);
      if (label != lastLabel) {
        rows.add(Padding(
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
          child: Text(label.toUpperCase(),
              style: const TextStyle(
                  color: AppColors.textMuted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
        ));
        lastLabel = label;
      }
      rows.add(_tile(g, d));
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
        children: rows,
      ),
    );
  }

  Widget _tile(Map<String, dynamic> game, DateTime? played) {
    final sys = game['_systemName']?.toString() ?? '';
    final logo = widget.systemLogos[sys] ?? _logos[sys];
    final count = int.tryParse('${game['playcount'] ?? 0}') ?? 0;
    final time = _duration(int.tryParse('${game['gametime'] ?? 0}') ?? 0);
    final details = [
      if (played != null) _ago(played),
      if (count > 0) '$count parties',
      if (time.isNotEmpty) time,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: AppColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          side: const BorderSide(color: AppColors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => GameDetailScreen(
              game: game,
              fetchImage: _fetch,
              systemLogo: logo,
              allGames: widget.allGames,
            ),
          )),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
            child: Row(children: [
              // Logo du système (déjà en cache dans la Bibliothèque)
              Container(
                width: 56, height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.all(4),
                child: logo == null
                    ? Text(game['_systemFullname']?.toString() ?? sys,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.textMuted, fontSize: 9))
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
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w600)),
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
                  Text(details,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
                ]),
              ),
              IconButton(
                tooltip: 'Jouer',
                onPressed: () => _launch(game),
                icon: Icon(Icons.play_circle_fill_rounded,
                    color: Theme.of(context).colorScheme.primary, size: 30),
              ),
            ]),
          ),
        ),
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
          ]),
        ),
      );
}
