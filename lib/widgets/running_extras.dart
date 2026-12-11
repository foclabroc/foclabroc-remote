import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/ssh_service.dart';
import '../theme/app_theme.dart';
import '../services/machine_store.dart';
import 'ui_kit.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Succès RetroAchievements et sauvegardes d'état du jeu en cours.
//
// Source 1 : l'API d'EmulationStation (/runningGame/achievements et
// /runningGame/savestates, ajoutées à ES fin novembre 2026).
// Source 2 (ES plus ancien) :
//   - succès : RetroAchievements directement, avec le jeton de connexion que
//     Batocera garde dans batocera.conf (global.retroachievements.token) ;
//     à défaut, l'API web avec la clé API perso de l'utilisateur ;
//   - sauvegardes : lecture des fichiers RetroArch dans /userdata/saves,
//     en lecture seule (le chargement demande l'API d'ES).
// ═══════════════════════════════════════════════════════════════════════════

const _kRaKeyPref = 'ra_web_api_key';
// Compte RA lu sur Batocera, gardé pour le hors ligne (jeton et clé sur le téléphone)
const _kRaConfPref = 'ra_conf_cache';
// Dernière liste de succès par jeu (affichée sans internet)
const _kRaResultPref = 'ra_result_cache_';

String _shQ(String s) => "'${s.replaceAll("'", "'\\''")}'";

/// Commande SSH directe (sans bash -l), sortie décodée en UTF-8.
Future<String> _run(SshService ssh, String cmd) async {
  final client = ssh.client;
  if (client == null || !ssh.isConnected) throw Exception('Non connecté');
  final session = await client.execute(cmd);
  final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
  await session.done;
  return utf8.decode(bytes, allowMalformed: true);
}

/// Appel à l'API locale d'ES : renvoie (code HTTP, corps). Code 0 = pas de réponse.
Future<(int, String)> _esCall(SshService ssh, String path, {String? postBody}) async {
  final post = postBody == null ? '' : '-X POST --data-raw ${_shQ(postBody)} ';
  final raw = await _run(ssh,
      "curl -s --max-time 8 $post-w '\\n__HTTP__%{http_code}' http://127.0.0.1:1234$path");
  final i = raw.lastIndexOf('__HTTP__');
  if (i < 0) return (0, raw);
  final code = int.tryParse(raw.substring(i + 8).trim()) ?? 0;
  return (code, raw.substring(0, i).trimRight());
}

/// Lit des valeurs de batocera.conf (clé exacte → valeur).
Future<Map<String, String>> _batoceraConf(SshService ssh, List<String> keys) async {
  final pattern = keys.map((k) => k.replaceAll('.', r'\.')).join('|');
  final raw = await _run(ssh,
      "grep -E ${_shQ('^($pattern)=')} /userdata/system/batocera.conf 2>/dev/null");
  final out = <String, String>{};
  for (final line in const LineSplitter().convert(raw)) {
    final eq = line.indexOf('=');
    if (eq > 0) out[line.substring(0, eq)] = line.substring(eq + 1).trim();
  }
  return out;
}

String _two(int n) => n.toString().padLeft(2, '0');
String _fmtDate(DateTime d) =>
    '${_two(d.day)}/${_two(d.month)}/${d.year} ${_two(d.hour)}:${_two(d.minute)}';

// ─── Succès ─────────────────────────────────────────────────────────────────

class RaAchievement {
  final String title;
  final String description;
  final int points;
  final String badgeUrl;
  final bool earned;
  final int id; // 0 = inconnu (page du jeu à la place)
  const RaAchievement({
    required this.title,
    required this.description,
    required this.points,
    required this.badgeUrl,
    required this.earned,
    this.id = 0,
  });
}

class RaProgress {
  final List<RaAchievement> achievements; // débloqués d'abord
  final bool hardcore;
  final String source; // 'es', 'token' ou 'web'
  const RaProgress(this.achievements, this.hardcore, this.source);

  Map<String, dynamic> toJson() => {
        'h': hardcore,
        's': source,
        'a': [
          for (final a in achievements)
            {'t': a.title, 'd': a.description, 'p': a.points, 'b': a.badgeUrl, 'e': a.earned, 'i': a.id},
        ],
      };

  static RaProgress fromJson(Map<String, dynamic> j) => RaProgress(
        [
          for (final m in (j['a'] as List).cast<Map<String, dynamic>>())
            RaAchievement(
              title: '${m['t']}',
              description: '${m['d']}',
              points: (m['p'] as num).toInt(),
              badgeUrl: '${m['b']}',
              earned: m['e'] == true,
              id: (m['i'] as num).toInt(),
            ),
        ],
        j['h'] == true,
        '${j['s']}',
      );
  int get total => achievements.length;
  int get won => achievements.where((a) => a.earned).length;
  int get points => achievements.fold(0, (s, a) => s + a.points);
  int get wonPoints => achievements.where((a) => a.earned).fold(0, (s, a) => s + a.points);
}

/// Résultat du chargement : progression, ou raison de ne pas en avoir.
class _RaResult {
  final RaProgress? progress;
  final bool needKey; // ES trop ancien et pas de clé API enregistrée
  final String? error;
  const _RaResult({this.progress, this.needKey = false, this.error});
}

Future<_RaResult> _loadAchievements(SshService ssh, int cheevosId, {bool fromRunningGame = true}) async {
  final prefs = await SharedPreferences.getInstance();
  Map<String, String> conf;
  try {
    conf = await _batoceraConf(ssh, [
      'global.retroachievements.username',
      'global.retroachievements.token',
      'global.retroachievements.hardcore',
    ]);
    if ((conf['global.retroachievements.username'] ?? '').isNotEmpty) {
      await prefs.setString(MachineStore.prefKey(_kRaConfPref), jsonEncode(conf));
    }
  } catch (_) {
    // Batocera injoignable : compte RA mémorisé (l'appel au site passe par internet)
    final s = prefs.getString(MachineStore.prefKey(_kRaConfPref));
    conf = s == null
        ? <String, String>{}
        : (jsonDecode(s) as Map).map((k, v) => MapEntry('$k', '$v'));
    fromRunningGame = false;
  }
  final hardcore = conf['global.retroachievements.hardcore'] == '1';

  // 1. API d'ES (versions récentes) : seulement pour le jeu EN COURS (depuis
  //    la Bibliothèque, ES renverrait les succès d'un autre jeu lancé)
  if (fromRunningGame) try {
    final (code, body) = await _esCall(ssh, '/runningGame/achievements');
    if (code == 200 && body.trim().startsWith('[')) {
      final list = (jsonDecode(body) as List).cast<Map<String, dynamic>>();
      if (list.isNotEmpty) {
        final items = list.map((m) {
          final sub = (m['subtitle'] ?? '').toString();
          // « 10 Points - description »
          final dash = sub.indexOf(' - ');
          final pts = int.tryParse(sub.split(' ').first) ?? 0;
          final image = (m['image'] ?? '').toString();
          return RaAchievement(
            title: (m['title'] ?? '').toString(),
            description: dash >= 0 ? sub.substring(dash + 3) : sub,
            points: pts,
            badgeUrl: image.replaceFirst('http://', 'https://'),
            earned: image.isNotEmpty && !image.endsWith('_lock.png'),
            id: int.tryParse('${m['id'] ?? m['achievementId'] ?? m['ID'] ?? ''}') ?? 0,
          );
        }).toList();
        return _RaResult(progress: RaProgress(items, hardcore, 'es'));
      }
    }
  } catch (_) {}

  final user = conf['global.retroachievements.username'] ?? '';
  final token = conf['global.retroachievements.token'] ?? '';

  // 2. Jeton de connexion enregistré par Batocera (rien à saisir) : même
  //    accès que RetroArch (dorequest.php, liste des succès + déblocages)
  if (user.isNotEmpty && token.isNotEmpty) {
    try {
      return _RaResult(progress: await _fromToken(user, token, cheevosId, hardcore));
    } on TimeoutException {
      return const _RaResult(error: 'RetroAchievements ne répond pas (pas d\'internet ?).');
    } catch (_) {
      // jeton expiré / refusé : on tente la clé API web si elle existe
    }
  }

  // 3. API web RetroAchievements (clé API perso)
  final key = prefs.getString(_kRaKeyPref) ?? '';
  if (user.isEmpty) return const _RaResult(error: 'Aucun compte RetroAchievements n\'est configuré sur Batocera (Réglages des jeux > RetroAchievements).');
  if (key.isEmpty) return const _RaResult(needKey: true);

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final uri = Uri.https('retroachievements.org', '/API/API_GetGameInfoAndUserProgress.php',
        {'y': key, 'u': user, 'g': '$cheevosId'});
    final req = await client.getUrl(uri);
    req.headers.set('User-Agent', 'foclabroc-remote');
    final resp = await req.close().timeout(const Duration(seconds: 12));
    final body = await resp.transform(utf8.decoder).join();
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      return const _RaResult(needKey: true, error: 'Clé API refusée par RetroAchievements, vérifie-la.');
    }
    if (resp.statusCode != 200) return _RaResult(error: 'Erreur RetroAchievements : ${resp.statusCode}');
    final data = jsonDecode(body) as Map<String, dynamic>;
    final raw = data['Achievements'];
    final map = raw is Map
        ? raw.values.cast<Map<String, dynamic>>().where((a) => !_isRaWarning(a)).toList()
        : <Map<String, dynamic>>[];
    bool earnedOf(Map<String, dynamic> a) {
      final h = (a['DateEarnedHardcore'] ?? '').toString().isNotEmpty;
      final s = (a['DateEarned'] ?? '').toString().isNotEmpty;
      // en hardcore, les succès obtenus en mode normal ne comptent pas (comme ES)
      return h || (!hardcore && s);
    }
    map.sort((a, b) {
      final ea = earnedOf(a), eb = earnedOf(b);
      if (ea != eb) return ea ? -1 : 1;
      return (int.tryParse('${a['DisplayOrder']}') ?? 0)
          .compareTo(int.tryParse('${b['DisplayOrder']}') ?? 0);
    });
    final items = map.map((a) {
      final earned = earnedOf(a);
      final badge = (a['BadgeName'] ?? '').toString();
      return RaAchievement(
        title: (a['Title'] ?? '').toString().trim(),
        description: (a['Description'] ?? '').toString().trim(),
        points: int.tryParse('${a['Points']}') ?? 0,
        badgeUrl: badge.isEmpty
            ? ''
            : 'https://media.retroachievements.org/Badge/$badge${earned ? '' : '_lock'}.png',
        earned: earned,
        id: int.tryParse('${a['ID']}') ?? 0,
      );
    }).toList();
    return _RaResult(progress: RaProgress(items, hardcore, 'web'));
  } on TimeoutException {
    return const _RaResult(error: 'RetroAchievements ne répond pas (pas d\'internet ?).');
  } catch (e) {
    return _RaResult(error: 'Erreur : $e');
  } finally {
    client.close();
  }
}

/// Succès « avertissement » injectés par le serveur RetroAchievements
/// (« Warning: Unknown Emulator », « Outdated Emulator »…, ID 101000001 et +) :
/// invisibles dans RetroArch / ES, ils ne doivent ni s'afficher ni compter.
bool _isRaWarning(Map<String, dynamic> a) => (int.tryParse('${a['ID']}') ?? 0) >= 101000000;

/// Requête dorequest.php (comme RetroArch) avec le jeton de Batocera.
Future<Map<String, dynamic>> _doRequest(Map<String, String> params) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await client.postUrl(Uri.https('retroachievements.org', '/dorequest.php'));
    req.headers.set('User-Agent', 'foclabroc-remote');
    req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
    req.write(Uri(queryParameters: params).query);
    final resp = await req.close().timeout(const Duration(seconds: 12));
    final body = await resp.transform(utf8.decoder).join();
    final data = jsonDecode(body) as Map<String, dynamic>;
    if (data['Success'] != true) throw Exception(data['Error'] ?? 'HTTP ${resp.statusCode}');
    return data;
  } finally {
    client.close();
  }
}

Future<RaProgress> _fromToken(String user, String token, int gameId, bool hardcore) async {
  final base = {'u': user, 't': token, 'g': '$gameId'};
  final results = await Future.wait([
    _doRequest({'r': 'patch', ...base}),
    _doRequest({'r': 'unlocks', ...base, 'h': '1'}),
    _doRequest({'r': 'unlocks', ...base, 'h': '0'}),
  ]);
  Set<int> ids(Map<String, dynamic> d) =>
      ((d['UserUnlocks'] as List?) ?? const []).map((e) => int.tryParse('$e') ?? 0).toSet();
  final hcUnlocks = ids(results[1]);
  final scUnlocks = ids(results[2]);
  final patch = (results[0]['PatchData'] as Map<String, dynamic>?) ?? const {};
  final list = ((patch['Achievements'] as List?) ?? const [])
      .cast<Map<String, dynamic>>()
      // Flags 3 = succès officiels (5 = non officiels, ignorés comme sur le site)
      .where((a) => '${a['Flags']}' == '3' && !_isRaWarning(a))
      .map((a) {
    final id = int.tryParse('${a['ID']}') ?? 0;
    // en hardcore, les succès obtenus en mode normal ne comptent pas (comme ES)
    final earned = hcUnlocks.contains(id) || (!hardcore && scUnlocks.contains(id));
    final badge = (a['BadgeName'] ?? '').toString();
    return RaAchievement(
      title: (a['Title'] ?? '').toString().trim(),
      description: (a['Description'] ?? '').toString().trim(),
      points: int.tryParse('${a['Points']}') ?? 0,
      badgeUrl: badge.isEmpty
          ? ''
          : 'https://media.retroachievements.org/Badge/$badge${earned ? '' : '_lock'}.png',
      earned: earned,
      id: id,
    );
  }).toList();
  // débloqués d'abord, ordre d'origine conservé
  final sorted = [...list.where((a) => a.earned), ...list.where((a) => !a.earned)];
  return RaProgress(sorted, hardcore, 'token');
}

/// Feuille « Succès » du jeu en cours.
class RunningAchievementsSheet extends StatefulWidget {
  final SshService ssh;
  final int cheevosId;
  final String gameName;
  /// false depuis la Bibliothèque (jeu pas forcément lancé)
  final bool fromRunningGame;
  const RunningAchievementsSheet({
    super.key,
    required this.ssh,
    required this.cheevosId,
    required this.gameName,
    this.fromRunningGame = true,
  });

  static Future<void> show(BuildContext context,
      {required SshService ssh,
      required int cheevosId,
      required String gameName,
      bool fromRunningGame = true}) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (_) => RunningAchievementsSheet(
          ssh: ssh, cheevosId: cheevosId, gameName: gameName, fromRunningGame: fromRunningGame),
    );
  }

  @override
  State<RunningAchievementsSheet> createState() => _RunningAchievementsSheetState();
}

class _RunningAchievementsSheetState extends State<RunningAchievementsSheet> {
  _RaResult? _result;
  bool _loading = true;
  DateTime? _cachedAt; // liste affichée depuis la copie enregistrée
  bool _hideEarned = false; // masquer les succès déjà débloqués (mémorisé)
  final _keyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => _hideEarned = p.getBool('ra_hide_earned') ?? false);
    });
  }

  Future<void> _toggleHideEarned() async {
    setState(() => _hideEarned = !_hideEarned);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool('ra_hide_earned', _hideEarned);
    } catch (_) {}
  }

  @override
  void dispose() {
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    _RaResult r;
    try {
      r = await _loadAchievements(widget.ssh, widget.cheevosId, fromRunningGame: widget.fromRunningGame);
    } catch (e) {
      r = _RaResult(error: '$e');
    }
    // Copie de la dernière liste, pour l'afficher sans internet
    DateTime? cachedAt;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$_kRaResultPref${widget.cheevosId}';
      if (r.progress != null) {
        await prefs.setString(key, jsonEncode({'at': DateTime.now().toIso8601String(), 'p': r.progress!.toJson()}));
      } else if (!r.needKey) {
        final s = prefs.getString(key);
        if (s != null) {
          final j = jsonDecode(s) as Map<String, dynamic>;
          r = _RaResult(progress: RaProgress.fromJson(j['p'] as Map<String, dynamic>));
          cachedAt = DateTime.tryParse('${j['at']}');
        }
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() { _result = r; _loading = false; _cachedAt = cachedAt; });
  }

  Future<void> _saveKey() async {
    final key = _keyCtrl.text.trim();
    if (key.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kRaKeyPref, key);
    _keyCtrl.clear();
    _load();
  }

  Future<void> _forgetKey() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kRaKeyPref);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => Column(children: [
        _SheetHeader(
          icon: Icons.emoji_events_rounded,
          color: AppColors.warning,
          title: 'Succès',
          subtitle: widget.gameName,
          actions: [
            if (_result?.progress?.source == 'web')
              IconButton(
                tooltip: 'Changer de clé API',
                onPressed: _forgetKey,
                icon: const Icon(Icons.key_off_rounded, size: 20, color: AppColors.textMuted),
              ),
            IconButton(
              tooltip: _hideEarned ? 'Afficher les succès débloqués' : 'Masquer les succès débloqués',
              onPressed: _toggleHideEarned,
              icon: Icon(_hideEarned ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                  size: 20, color: _hideEarned ? AppColors.warning : AppColors.textMuted),
            ),
            IconButton(
              tooltip: 'Actualiser',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded, size: 20, color: AppColors.textMuted),
            ),
          ],
        ),
        Expanded(child: _body(scroll)),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => launchUrl(
                    Uri.parse('https://retroachievements.org/game/${widget.cheevosId}'),
                    mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('Voir sur RetroAchievements'),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _body(ScrollController scroll) {
    if (_loading) return const SkeletonList(count: 6);
    final r = _result;
    if (r == null) return const SizedBox.shrink();
    if (r.needKey) return _keyForm(scroll, r.error);
    if (r.error != null) return _message(Icons.error_outline_rounded, r.error!, AppColors.danger);
    final p = r.progress!;
    if (p.total == 0) return _message(Icons.emoji_events_outlined, 'Ce jeu n\'a pas de succès.', AppColors.textMuted);
    final ratio = p.total == 0 ? 0.0 : p.won / p.total;
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      children: [
        // Progression
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surfaceHigh,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text('${p.won} / ${p.total}',
                  style: const TextStyle(color: AppColors.text, fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(width: 8),
              Text('débloqués', style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
              const Spacer(),
              Text('${(ratio * 100).round()} %',
                  style: const TextStyle(color: AppColors.warning, fontSize: 16, fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 8,
                color: AppColors.warning,
                backgroundColor: Colors.white10,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 6, children: [
              _Chip(Icons.stars_rounded, '${p.wonPoints} / ${p.points} points', AppColors.warning),
              if (p.hardcore) const _Chip(Icons.local_fire_department_rounded, 'Hardcore', AppColors.danger),
            ]),
          ]),
        ),
        if (_cachedAt != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(children: [
              const Icon(Icons.cloud_off_rounded, size: 15, color: AppColors.warning),
              const SizedBox(width: 6),
              Expanded(
                child: Text('Hors ligne : liste enregistrée le ${_fmtDate(_cachedAt!)}',
                    style: const TextStyle(color: AppColors.warning, fontSize: 11.5)),
              ),
            ]),
          ),
        const SizedBox(height: 12),
        for (final a in p.achievements)
          if (!_hideEarned || !a.earned) _AchievementTile(a, gameId: widget.cheevosId),
        if (_hideEarned && p.achievements.isNotEmpty && p.achievements.every((a) => a.earned))
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: Text('Tous les succès sont débloqués 🎉',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
          ),
      ],
    );
  }

  Widget _keyForm(ScrollController scroll, String? error) {
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      children: [
        const Icon(Icons.vpn_key_rounded, size: 40, color: AppColors.warning),
        const SizedBox(height: 12),
        const Text('Clé API RetroAchievements',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        const Text('Ta version de Batocera ne transmet pas les succès à l\'appli. Avec ta clé API personnelle (gratuite), l\'appli les lit directement sur RetroAchievements pour le compte configuré sur Batocera.\n\nretroachievements.org > Paramètres > Clé API Web.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.4)),
        if (error != null) ...[
          const SizedBox(height: 10),
          Text(error, textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.danger, fontSize: 13)),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _keyCtrl,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(color: AppColors.text, fontSize: 14),
          decoration: const InputDecoration(
            labelText: 'Clé API Web',
            prefixIcon: Icon(Icons.key_rounded, size: 18),
          ),
          onSubmitted: (_) => _saveKey(),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => launchUrl(Uri.parse('https://retroachievements.org/settings'),
                  mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('Obtenir ma clé'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: ElevatedButton.icon(
              onPressed: _saveKey,
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('Enregistrer'),
            ),
          ),
        ]),
      ],
    );
  }
}

class _AchievementTile extends StatelessWidget {
  final RaAchievement a;
  final int gameId;
  const _AchievementTile(this.a, {required this.gameId});

  /// Page du succès sur le site RA (page du jeu si l'id est inconnu).
  void _open() {
    final url = a.id > 0
        ? 'https://retroachievements.org/achievement/${a.id}'
        : 'https://retroachievements.org/game/$gameId';
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _open,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
      opacity: a.earned ? 1 : 0.55,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
              color: a.earned ? AppColors.warning.withValues(alpha: 0.35) : AppColors.border),
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: a.badgeUrl.isEmpty
                ? Container(width: 48, height: 48, color: Colors.white10)
                : Image.network(a.badgeUrl, width: 48, height: 48, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        Container(width: 48, height: 48, color: Colors.white10,
                            child: const Icon(Icons.emoji_events_outlined, color: Colors.white24))),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(a.title,
                      style: const TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 6),
                Text('${a.points} pts',
                    style: const TextStyle(color: AppColors.warning, fontSize: 12, fontWeight: FontWeight.w600)),
              ]),
              const SizedBox(height: 3),
              Text(a.description,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.3)),
            ]),
          ),
          const SizedBox(width: 6),
          Icon(a.earned ? Icons.check_circle_rounded : Icons.lock_outline_rounded,
              size: 18, color: a.earned ? AppColors.success : AppColors.textMuted),
        ]),
      ),
      ),
    );
  }
}

// ─── Sauvegardes d'état ─────────────────────────────────────────────────────

class SaveStateItem {
  final int slot; // -1 = sauvegarde auto
  final String title;
  final String subtitle;
  final String image; // chemin sur Batocera (peut être vide)
  final String file; // fichier de la sauvegarde (vide si fourni par ES)
  const SaveStateItem(this.slot, this.title, this.subtitle, this.image, [this.file = '']);
}

/// Comment charger une sauvegarde : API d'ES, commande RetroArch, ou pas possible.
enum _LoadVia { es, retroarch, relaunch, none }

/// Script exécuté sur Batocera pour relancer le jeu sur une sauvegarde, comme
/// ES le fait pour RetroArch : sauvegarde copiée en .state.auto (l'ancienne
/// gardée en .bak), chargement auto activé pour ce jeu (<système>["<rom>"].autosave)
/// le temps du lancement, arrêt du jeu puis relance par l'API d'ES, réglage
/// remis comme avant 20 s plus tard.
const _relaunchScript = r'''
import os, sys, shutil, time, json, urllib.request
# Relance le jeu en cours directement sur une sauvegarde d'état, comme ES le
# fait pour RetroArch : sauvegarde copiée en .state.auto + chargement auto
# activé pour ce jeu le temps du lancement, puis réglage remis comme avant.
system, gsname, rompath, src, auto = sys.argv[1:6]
CONF = '/userdata/system/batocera.conf'
ES = 'http://127.0.0.1:1234'
key = '%s["%s"].autosave' % (system, gsname)

def es(path, data=None):
    try:
        req = urllib.request.Request(ES + path, data=data, method='POST' if data is not None else 'GET')
        with urllib.request.urlopen(req, timeout=5) as r:
            return r.read().decode('utf-8', 'replace')
    except Exception:
        return ''

def set_key(value):
    # value None = supprime la ligne ; écriture atomique
    with open(CONF, encoding='utf-8', errors='surrogateescape') as f:
        lines = f.read().split('\n')
    out, done = [], False
    for l in lines:
        if l.startswith(key + '='):
            if value is not None and not done:
                out.append(key + '=' + value)
            done = True
        else:
            out.append(l)
    if value is not None and not done:
        if out and out[-1] == '':
            out.insert(len(out) - 1, key + '=' + value)
        else:
            out.append(key + '=' + value)
    tmp = CONF + '.foclabroc.tmp'
    with open(tmp, 'w', encoding='utf-8', errors='surrogateescape') as f:
        f.write('\n'.join(out))
    os.replace(tmp, CONF)

def get_key():
    try:
        with open(CONF, encoding='utf-8', errors='surrogateescape') as f:
            for l in f.read().split('\n'):
                if l.startswith(key + '='):
                    return l[len(key) + 1:]
    except Exception:
        pass
    return None

if not os.path.isfile(src):
    print('ERR:nostate'); sys.exit(0)

# 1. sauvegarde choisie -> .state.auto (l'ancienne gardée en .bak)
if os.path.abspath(src) != os.path.abspath(auto):
    for ext in ('', '.png'):
        if os.path.isfile(auto + ext):
            shutil.copy2(auto + ext, auto + ext + '.bak')
    shutil.copy2(src, auto)
    if os.path.isfile(src + '.png'):
        shutil.copy2(src + '.png', auto + '.png')
    elif os.path.isfile(auto + '.png'):
        os.remove(auto + '.png')

# 2. chargement auto activé pour ce jeu seulement
old = get_key()
set_key('1')

# 3. arrêt du jeu en cours, puis relance par ES
es('/emukill')
for _ in range(40):
    r = es('/runningGame')
    if r == '' or '"msg"' in r:
        break
    time.sleep(0.5)
time.sleep(1.5)
es('/launch', rompath.encode('utf-8'))
print('OK', flush=True)

# 4. réglage remis comme avant, une fois le jeu démarré (processus détaché)
if os.fork() == 0:
    os.setsid()
    fd = os.open(os.devnull, os.O_RDWR)
    for n in (0, 1, 2):
        os.dup2(fd, n)
    time.sleep(20)
    try:
        set_key(old)
    except Exception:
        pass
    os._exit(0)
''';

/// État des commandes réseau de RetroArch (quand ES ne sait pas charger).
enum _RaState { ready, needEnable, needRestart, hardcore, unsupported }

class _StatesResult {
  final List<SaveStateItem> items;
  final _LoadVia via;
  final _RaState ra;
  final String? error;
  const _StatesResult(this.items, this.via, {this.ra = _RaState.unsupported, this.error});
  bool get canLoad => via != _LoadVia.none;
}

/// Envoie une commande à RetroArch (UDP 55355, depuis Batocera) et renvoie sa
/// réponse, ou « NOREPLY » si RetroArch n'écoute pas (commandes réseau coupées).
Future<String> _raCommand(SshService ssh, String cmd) async {
  final script = 'import socket\n'
      's=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)\n'
      's.settimeout(1.5)\n'
      "s.sendto(b'$cmd',('127.0.0.1',55355))\n"
      'try:\n'
      '    print(s.recv(512).decode())\n'
      'except Exception:\n'
      "    print('NOREPLY')\n";
  return (await _run(ssh, 'python3 -c ${_shQ(script)} 2>/dev/null')).trim();
}

Future<_StatesResult> _loadStates(
    SshService ssh, String systemName, String romPath, String emulator) async {
  // 1. API d'ES : liste + chargement
  try {
    final (code, body) = await _esCall(ssh, '/runningGame/savestates');
    if (code == 200 && body.trim().startsWith('[')) {
      final list = (jsonDecode(body) as List).cast<Map<String, dynamic>>();
      return _StatesResult(
        list.map((m) => SaveStateItem(
              int.tryParse('${m['id']}') ?? 0,
              (m['title'] ?? '').toString(),
              (m['subtitle'] ?? '').toString(),
              (m['image'] ?? '').toString(),
            )).toList(),
        _LoadVia.es,
      );
    }
  } catch (_) {}

  // 2. ES plus ancien : fichiers RetroArch (<rom>.state, .stateN, .state.auto)
  if (systemName.isEmpty || romPath.isEmpty) return const _StatesResult([], _LoadVia.none);
  final file = romPath.split('/').last;
  final dot = file.lastIndexOf('.');
  final base = dot > 0 ? file.substring(0, dot) : file;
  final dir = '/userdata/saves/$systemName';
  final raw = await _run(ssh,
      'd=${_shQ(dir)}; b=${_shQ(base)}; '
      r'for f in "$d/$b".state*; do case "$f" in *.png) continue;; esac; '
      r'[ -f "$f" ] || continue; p=""; [ -f "$f.png" ] && p="$f.png"; '
      r'echo "$(stat -c %Y "$f")|$f|$p"; done 2>/dev/null');
  final found = <(int, SaveStateItem)>[];
  for (final line in const LineSplitter().convert(raw)) {
    final parts = line.split('|');
    if (parts.length < 3) continue;
    final secs = int.tryParse(parts[0]) ?? 0;
    final path = parts[1];
    final suffix = path.substring(path.lastIndexOf('.state') + 6);
    final slot = suffix == '.auto' ? -1 : (suffix.isEmpty ? 0 : int.tryParse(suffix));
    if (slot == null) continue;
    found.add((secs, SaveStateItem(
      slot,
      slot < 0 ? 'Sauvegarde auto' : 'Slot $slot',
      _fmtDate(DateTime.fromMillisecondsSinceEpoch(secs * 1000)),
      parts.sublist(2).join('|'),
      path,
    )));
  }
  found.sort((a, b) => b.$1.compareTo(a.$1)); // plus récente d'abord
  final items = [for (final f in found) f.$2];

  // 3. Chargement par RetroArch (commande LOAD_STATE_SLOT), possible si ses
  //    commandes réseau sont activées (option de batocera.conf)
  if (emulator.isNotEmpty && emulator != 'libretro') {
    return _StatesResult(items, _LoadVia.none);
  }
  final conf = await _batoceraConf(ssh, [
    'global.retroarch.network_cmd_enable',
    'global.retroachievements',
    'global.retroachievements.hardcore',
  ]);
  // en hardcore, RetroArch refuse de charger une sauvegarde
  if (conf['global.retroachievements'] == '1' && conf['global.retroachievements.hardcore'] == '1') {
    return _StatesResult(items, _LoadVia.none, ra: _RaState.hardcore);
  }
  final reply = await _raCommand(ssh, 'GET_STATUS');
  if (reply.startsWith('GET_STATUS')) {
    return _StatesResult(items, _LoadVia.retroarch, ra: _RaState.ready);
  }
  // 4. Sinon : relance du jeu directement sur la sauvegarde (méthode d'ES)
  return _StatesResult(items, _LoadVia.relaunch,
      ra: conf['global.retroarch.network_cmd_enable'] == 'true'
          ? _RaState.needRestart
          : _RaState.needEnable);
}

/// Feuille « Sauvegardes d'état » du jeu en cours.
class RunningSaveStatesSheet extends StatefulWidget {
  final SshService ssh;
  final String systemName;
  final String romPath;
  final String gameName;
  final String emulator;
  /// Appelé juste avant une relance (bloque la finalisation des scraps)
  final VoidCallback? onRelaunch;
  const RunningSaveStatesSheet({
    super.key,
    required this.ssh,
    required this.systemName,
    required this.romPath,
    required this.gameName,
    this.emulator = '',
    this.onRelaunch,
  });

  static Future<void> show(BuildContext context,
      {required SshService ssh,
      required String systemName,
      required String romPath,
      required String gameName,
      String emulator = '',
      VoidCallback? onRelaunch}) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (_) => RunningSaveStatesSheet(
          ssh: ssh, systemName: systemName, romPath: romPath, gameName: gameName,
          emulator: emulator, onRelaunch: onRelaunch),
    );
  }

  @override
  State<RunningSaveStatesSheet> createState() => _RunningSaveStatesSheetState();
}

class _RunningSaveStatesSheetState extends State<RunningSaveStatesSheet> {
  _StatesResult? _result;
  bool _loading = true;
  bool _busy = false;
  final Map<String, Uint8List?> _thumbs = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    _StatesResult r;
    try {
      r = await _loadStates(widget.ssh, widget.systemName, widget.romPath, widget.emulator);
    } catch (e) {
      r = _StatesResult(const [], _LoadVia.none, error: '$e');
    }
    if (!mounted) return;
    setState(() { _result = r; _loading = false; });
    for (final s in r.items) {
      if (s.image.isEmpty || _thumbs.containsKey(s.image)) continue;
      _thumbs[s.image] = null;
      widget.ssh.downloadFile(s.image).then((b) {
        if (mounted) setState(() => _thumbs[s.image] = b);
      }).catchError((_) {});
    }
  }

  Future<void> _enableRetroArchCommands() async {
    setState(() => _busy = true);
    try {
      await _run(widget.ssh,
          'batocera-settings-set global.retroarch.network_cmd_enable true 2>/dev/null || '
          "echo 'global.retroarch.network_cmd_enable=true' >> /userdata/system/batocera.conf");
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Activé. Relance le jeu pour charger les sauvegardes depuis l\'appli.')));
    _load();
  }

  Future<void> _loadState(SaveStateItem s) async {
    final via = _result?.via ?? _LoadVia.none;
    // RetroArch ne recharge que les slots numérotés (pas la sauvegarde auto)
    if (via == _LoadVia.retroarch && s.slot < 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('La sauvegarde auto ne se charge qu\'au lancement du jeu.')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Charger cette sauvegarde ?'),
        content: Text('${s.title} · ${s.subtitle}\n\n'
            '${via == _LoadVia.relaunch ? 'Le jeu va être relancé directement sur cette sauvegarde (quelques secondes). La progression non sauvegardée sera perdue. Ta sauvegarde auto actuelle est gardée en copie (.bak).' : 'Le jeu va reprendre à cette sauvegarde. La progression non sauvegardée sera perdue.'}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Charger')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    var success = false;
    try {
      if (via == _LoadVia.es) {
        final (code, body) =
            await _esCall(widget.ssh, '/runningGame/savestates/load', postBody: '${s.slot}');
        success = code == 200 && body.contains('OK');
      } else if (via == _LoadVia.retroarch) {
        final reply = await _raCommand(widget.ssh, 'LOAD_STATE_SLOT ${s.slot}');
        success = reply.startsWith('LOAD_STATE_SLOT');
      } else if (via == _LoadVia.relaunch && s.file.isNotEmpty) {
        widget.onRelaunch?.call();
        final romFile = widget.romPath.split('/').last;
        // nom de réglage par jeu, comme ES (FileData::getConfigurationName)
        final gsName = romFile.replaceAll('=', '').replaceAll('#', '');
        final auto = '${s.file.substring(0, s.file.lastIndexOf('.state'))}.state.auto';
        const script = '/tmp/.foclabroc_relaunch.py';
        final out = await _run(widget.ssh,
            'echo ${base64.encode(utf8.encode(_relaunchScript))} | base64 -d > $script && '
            'python3 $script ${_shQ(widget.systemName)} ${_shQ(gsName)} '
            '${_shQ(widget.romPath)} ${_shQ(s.file)} ${_shQ(auto)} 2>&1; rm -f $script');
        success = out.contains('OK');
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
    final messenger = ScaffoldMessenger.of(context);
    if (success) Navigator.of(context).pop();
    messenger.showSnackBar(SnackBar(
      content: Text(success
          ? (via == _LoadVia.relaunch ? 'Relance du jeu sur la sauvegarde…' : 'Sauvegarde chargée.')
          : 'Impossible de charger cette sauvegarde.'),
      backgroundColor: success ? AppColors.surfaceHigh : AppColors.danger,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => Column(children: [
        _SheetHeader(
          icon: Icons.save_rounded,
          color: Colors.lightBlueAccent,
          title: 'Sauvegardes d\'état',
          subtitle: widget.gameName,
          actions: [
            IconButton(
              tooltip: 'Actualiser',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded, size: 20, color: AppColors.textMuted),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(child: _body(scroll)),
      ]),
    );
  }

  Widget _body(ScrollController scroll) {
    if (_loading) return const SkeletonList(count: 6);
    final r = _result!;
    if (r.error != null) return _message(Icons.error_outline_rounded, r.error!, AppColors.danger);
    final (String? noticeText, bool showEnable) = switch (r.via) {
      _LoadVia.es || _LoadVia.retroarch => (null, false),
      _LoadVia.relaunch => r.ra == _RaState.needRestart
          ? ('Toucher une sauvegarde relance le jeu directement dessus. Commandes RetroArch activées : après une relance, le chargement sera instantané.', false)
          : ('Toucher une sauvegarde relance le jeu directement dessus (comme le menu de Batocera). Pour un chargement instantané sans relance, active les commandes RetroArch (effectif au prochain lancement d\'un jeu).', true),
      _LoadVia.none => switch (r.ra) {
          _RaState.needEnable => ('Pour charger une sauvegarde depuis l\'appli, RetroArch doit accepter les commandes réseau. Active-le une fois : ce sera effectif au prochain lancement d\'un jeu.', true),
          _RaState.needRestart => ('Commandes RetroArch activées : relance le jeu pour pouvoir charger les sauvegardes depuis l\'appli.', false),
          _RaState.hardcore => ('Mode hardcore RetroAchievements actif : RetroArch interdit de charger une sauvegarde.', false),
          _ => ('Lecture seule : cet émulateur ne permet pas de charger une sauvegarde à distance. Charge-la depuis son menu.', false),
        },
    };
    final notice = noticeText == null
        ? null
        : Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.lightBlueAccent.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: Colors.lightBlueAccent.withValues(alpha: 0.3)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.info_outline_rounded, size: 18, color: Colors.lightBlueAccent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(noticeText,
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.35)),
                ),
              ]),
              if (showEnable) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: ElevatedButton.icon(
                    onPressed: _busy ? null : _enableRetroArchCommands,
                    icon: const Icon(Icons.power_settings_new_rounded, size: 16),
                    label: const Text('Activer'),
                  ),
                ),
              ],
            ]),
          );
    return CustomScrollView(controller: scroll, slivers: [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        sliver: SliverToBoxAdapter(child: notice ?? const SizedBox.shrink()),
      ),
      if (r.items.isEmpty)
        SliverFillRemaining(
          hasScrollBody: false,
          child: _message(Icons.save_outlined, 'Aucune sauvegarde d\'état pour ce jeu.', AppColors.textMuted),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          sliver: SliverGrid.count(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.05,
            children: [for (final st in r.items) _stateCard(st, r.canLoad)],
          ),
        ),
    ]);
  }

  Widget _stateCard(SaveStateItem s, bool canLoad) {
    final thumb = _thumbs[s.image];
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canLoad && !_busy ? () => _loadState(s) : null,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: thumb != null
                ? Image.memory(thumb, fit: BoxFit.cover, gaplessPlayback: true)
                : Container(
                    color: Colors.black26,
                    child: const Icon(Icons.image_outlined, color: Colors.white24, size: 32),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(s.slot < 0 ? Icons.autorenew_rounded : Icons.save_rounded,
                    size: 14, color: Colors.lightBlueAccent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(s.title,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
                ),
                if (canLoad) const Icon(Icons.play_arrow_rounded, size: 18, color: AppColors.success),
              ]),
              const SizedBox(height: 2),
              Text(s.subtitle,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
            ]),
          ),
        ]),
      ),
    );
  }
}

// ─── Éléments communs ───────────────────────────────────────────────────────

Widget _message(IconData icon, String text, Color color) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 40, color: color),
          const SizedBox(height: 12),
          Text(text, textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 14, height: 1.4)),
        ]),
      ),
    );

class _Chip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  const _Chip(this.icon, this.label, this.color);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
        ]),
      );
}

class _SheetHeader extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final List<Widget> actions;
  const _SheetHeader({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) => Column(children: [
        const SizedBox(height: 8),
        Container(
          width: 40, height: 4,
          decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 8),
          child: Row(children: [
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.14), shape: BoxShape.circle),
              child: Icon(icon, size: 19, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title,
                    style: const TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
                if (subtitle.isNotEmpty)
                  Text(subtitle,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
              ]),
            ),
            ...actions,
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.textMuted),
            ),
          ]),
        ),
        const Divider(height: 1),
      ]);
}

// ─── Codes de triche et shaders (RetroArch, pendant la partie) ──────────────
//
// Passent par les commandes réseau de RetroArch (comme le chargement
// instantané des sauvegardes) : CHEAT_INDEX_PLUS / CHEAT_TOGGLE et SET_SHADER.

/// RetroArch prêt à recevoir des commandes ? (ready / needEnable / needRestart)
Future<_RaState> _raCommandsState(SshService ssh) async {
  final reply = await _raCommand(ssh, 'GET_STATUS');
  if (reply.startsWith('GET_STATUS')) return _RaState.ready;
  final conf = await _batoceraConf(ssh, ['global.retroarch.network_cmd_enable']);
  return conf['global.retroarch.network_cmd_enable'] == 'true'
      ? _RaState.needRestart
      : _RaState.needEnable;
}

/// Envoie plusieurs commandes à RetroArch à la suite (petit délai entre deux).
Future<void> _raBatch(SshService ssh, List<String> cmds) async {
  final list = cmds
      .map((c) => "b'${c.replaceAll(r'\', r'\\').replaceAll("'", r"\'")}'")
      .join(',');
  final script = 'import socket,time\\n'
      's=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)\\n'
      'for c in [$list]:\\n'
      "    s.sendto(c,('127.0.0.1',55355))\\n"
      '    time.sleep(0.05)\\n';
  await _run(ssh, 'python3 -c ${_shQ(script)} 2>/dev/null');
}

Future<void> _enableRaCommands(SshService ssh) => _run(ssh,
    'batocera-settings-set global.retroarch.network_cmd_enable true 2>/dev/null || '
    "echo 'global.retroarch.network_cmd_enable=true' >> /userdata/system/batocera.conf");

/// Bandeau « commandes RetroArch à activer / jeu à relancer ».
Widget _raNotReady(_RaState st, VoidCallback onEnable, bool busy) => Padding(
      padding: const EdgeInsets.all(20),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.settings_remote_rounded, size: 40, color: Colors.lightBlueAccent),
        const SizedBox(height: 12),
        Text(st == _RaState.needRestart ? 'Commandes RetroArch activées : relance le jeu pour pouvoir charger les sauvegardes depuis l\'appli.' : 'Cette fonction passe par les commandes réseau de RetroArch. Active-les une fois : ce sera effectif au prochain lancement d\'un jeu.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 13.5, height: 1.4)),
        if (st == _RaState.needEnable) ...[
          const SizedBox(height: 14),
          ElevatedButton.icon(
            onPressed: busy ? null : onEnable,
            icon: const Icon(Icons.power_settings_new_rounded, size: 16),
            label: const Text('Activer'),
          ),
        ],
      ]),
    );

/// Script Batocera : liste les codes chargés pour le jeu (fichier propre au
/// jeu que RetroArch charge au lancement), ou cherche des codes dans la base
/// /userdata/cheats/cht ; « install » copie un fichier de la base à la place
/// du fichier du jeu, tous les codes désactivés.
const _cheatsScript = r'''
import os, re, sys, json, glob
action, core, rom = sys.argv[1], sys.argv[2], sys.argv[3]
SAVES, DB = '/userdata/cheats/saves', '/userdata/cheats/cht'
base = os.path.splitext(os.path.basename(rom))[0]

def corename():
    # nom de bibliothèque du cœur (dossier utilisé par RetroArch)
    for d in ('/usr/share/libretro/info', '/usr/lib/libretro', '/userdata/system/configs/retroarch/cores'):
        f = os.path.join(d, core + '_libretro.info')
        try:
            for l in open(f, encoding='utf-8', errors='replace'):
                m = re.match(r'\s*corename\s*=\s*"?(.*?)"?\s*$', l)
                if m:
                    return m.group(1)
        except Exception:
            pass
    for f in glob.glob(os.path.join(SAVES, '*', base + '.cht')):
        return os.path.basename(os.path.dirname(f))
    return ''

def parse(f):
    txt = open(f, encoding='utf-8', errors='replace').read()
    n = int((re.search(r'^\s*cheats\s*=\s*"?(\d+)', txt, re.M) or [0, 0])[1])
    out = []
    for i in range(n):
        d = re.search(r'^\s*cheat%d_desc\s*=\s*"(.*)"' % i, txt, re.M)
        e = re.search(r'^\s*cheat%d_enable\s*=\s*"?(\w+)' % i, txt, re.M)
        out.append({'desc': d.group(1) if d else 'Code %d' % (i + 1),
                    'enable': bool(e and e.group(1).lower() == 'true')})
    return out

def norm(s):
    s = re.sub(r'[\(\[].*?[\)\]]', '', s.lower())
    return re.sub(r'[^a-z0-9]', '', s)

cn = corename()
target = os.path.join(SAVES, cn, base + '.cht') if cn else ''

if action == 'list':
    res = {'corename': cn, 'file': '', 'cheats': [], 'candidates': []}
    if target and os.path.isfile(target):
        res['file'] = target
        res['cheats'] = parse(target)
    else:
        key, found = norm(base), []
        for f in glob.glob(os.path.join(DB, '**', '*.cht'), recursive=True):
            k = norm(os.path.splitext(os.path.basename(f))[0])
            if not k:
                continue
            if k == key:
                found.append((0, f))
            elif k.startswith(key) or key.startswith(k):
                found.append((1, f))
        found.sort()
        res['candidates'] = [{'path': f, 'name': os.path.basename(f), 'folder': os.path.basename(os.path.dirname(f))}
                             for _, f in found[:20]]
    print(json.dumps(res))
elif action == 'install':
    src = sys.argv[4]
    if not cn:
        print('ERR:core'); sys.exit(0)
    txt = open(src, encoding='utf-8', errors='replace').read()
    txt = re.sub(r'^(\s*cheat\d+_enable\s*=\s*).*$', r'\1false', txt, flags=re.M)
    os.makedirs(os.path.dirname(target), exist_ok=True)
    open(target, 'w', encoding='utf-8').write(txt)
    print('OK')
''';

String _pyRun(String script, List<String> args) =>
    'echo ${base64.encode(utf8.encode(script))} | base64 -d > /tmp/.foclabroc_tool.py && '
    'python3 /tmp/.foclabroc_tool.py ${args.map(_shQ).join(' ')} 2>&1; rm -f /tmp/.foclabroc_tool.py';

/// Position du curseur de codes de RetroArch et état des codes, par processus
/// (un nouveau lancement remet le curseur à 0).
final Map<String, int> _cheatPtr = {};
final Map<String, List<bool>> _cheatOn = {};

class RunningCheatsSheet extends StatefulWidget {
  final SshService ssh;
  final String core;
  final String romPath;
  final String gameName;
  final VoidCallback? onRelaunch;
  const RunningCheatsSheet({
    super.key,
    required this.ssh,
    required this.core,
    required this.romPath,
    required this.gameName,
    this.onRelaunch,
  });

  static Future<void> show(BuildContext context,
      {required SshService ssh,
      required String core,
      required String romPath,
      required String gameName,
      VoidCallback? onRelaunch}) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (_) => RunningCheatsSheet(
          ssh: ssh, core: core, romPath: romPath, gameName: gameName, onRelaunch: onRelaunch),
    );
  }

  @override
  State<RunningCheatsSheet> createState() => _RunningCheatsSheetState();
}

class _RunningCheatsSheetState extends State<RunningCheatsSheet> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  _RaState _ra = _RaState.unsupported;
  bool _hardcore = false;
  String _session = ''; // PID de RetroArch
  List<Map<String, dynamic>> _cheats = [];
  List<Map<String, dynamic>> _candidates = [];
  bool _hasFile = false;
  bool _installedThisSession = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final conf = await _batoceraConf(widget.ssh,
          ['global.retroachievements', 'global.retroachievements.hardcore']);
      _hardcore = conf['global.retroachievements'] == '1' &&
          conf['global.retroachievements.hardcore'] == '1';
      _ra = await _raCommandsState(widget.ssh);
      _session = (await _run(widget.ssh, 'pidof retroarch 2>/dev/null')).trim();
      final out = await _run(widget.ssh, _pyRun(_cheatsScript, ['list', widget.core, widget.romPath]));
      final data = jsonDecode(out.substring(out.indexOf('{'))) as Map<String, dynamic>;
      _hasFile = (data['file'] ?? '').toString().isNotEmpty;
      _cheats = (data['cheats'] as List).cast<Map<String, dynamic>>();
      _candidates = (data['candidates'] as List).cast<Map<String, dynamic>>();
      // états initiaux = ceux du fichier, pour ce lancement de RetroArch
      _cheatOn.putIfAbsent(_session, () => [for (final c in _cheats) c['enable'] == true]);
      _cheatPtr.putIfAbsent(_session, () => 0);
    } catch (e) {
      _error = 'Impossible de lire les codes de triche.';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _toggle(int i) async {
    final on = _cheatOn[_session];
    if (on == null || i >= on.length) return;
    setState(() => _busy = true);
    try {
      final n = _cheats.length;
      final ptr = _cheatPtr[_session] ?? 0;
      final steps = ((i - ptr) % n + n) % n;
      await _raBatch(widget.ssh, [
        for (var k = 0; k < steps; k++) 'CHEAT_INDEX_PLUS',
        'CHEAT_TOGGLE',
      ]);
      _cheatPtr[_session] = i;
      on[i] = !on[i];
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _install(Map<String, dynamic> c) async {
    setState(() => _busy = true);
    var ok = false;
    try {
      final out = await _run(widget.ssh,
          _pyRun(_cheatsScript, ['install', widget.core, widget.romPath, c['path'].toString()]));
      ok = out.contains('OK');
    } catch (_) {}
    if (!mounted) return;
    setState(() { _busy = false; if (ok) _installedThisSession = true; });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(ok ? 'Codes prêts pour ce jeu.' : 'Impossible de préparer les codes (cœur RetroArch inconnu ?).'),
      backgroundColor: ok ? AppColors.surfaceHigh : AppColors.danger,
    ));
  }

  /// Relance le jeu pour que RetroArch charge le fichier de codes
  Future<void> _relaunch() async {
    widget.onRelaunch?.call();
    setState(() => _busy = true);
    try {
      await _run(widget.ssh, 'curl -s http://127.0.0.1:1234/emukill');
      for (var k = 0; k < 20; k++) {
        await Future.delayed(const Duration(milliseconds: 500));
        final r = await _run(widget.ssh, 'curl -s --max-time 3 http://127.0.0.1:1234/runningGame');
        if (r.isEmpty || r.contains('"msg"')) break;
      }
      await Future.delayed(const Duration(milliseconds: 1500));
      await _run(widget.ssh, 'curl -s -X POST http://127.0.0.1:1234/launch -d ${_shQ(widget.romPath)}');
    } catch (_) {}
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => Column(children: [
        _SheetHeader(
          icon: Icons.auto_fix_high_rounded,
          color: Colors.greenAccent,
          title: 'Codes de triche',
          subtitle: widget.gameName,
          actions: [
            IconButton(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded, size: 20, color: AppColors.textMuted),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(child: _body(scroll)),
      ]),
    );
  }

  Widget _body(ScrollController scroll) {
    if (_loading) return const SkeletonList(count: 6);
    if (_error != null) return _message(Icons.error_outline_rounded, _error!, AppColors.danger);
    if (_hardcore) return _message(Icons.local_fire_department_rounded, 'Mode hardcore RetroAchievements actif : RetroArch interdit les codes de triche.', AppColors.danger);

    // Pas encore de fichier de codes pour ce jeu
    if (!_hasFile) {
      if (_installedThisSession) {
        return _relaunchPrompt();
      }
      if (_candidates.isEmpty) return _message(Icons.search_off_rounded, 'Aucun code trouvé pour ce jeu dans /userdata/cheats/cht. Télécharge la base de codes depuis RetroArch (menu > Mise à jour en ligne > Mettre à jour les codes de triche).', AppColors.textMuted);
      return ListView(
        controller: scroll,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        children: [
          const Text('Codes trouvés dans la base. Choisis le fichier qui correspond à ton jeu : il sera chargé par RetroArch au prochain lancement (tous les codes désactivés).',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.4)),
          const SizedBox(height: 10),
          for (final c in _candidates)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Material(
                color: AppColors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  side: const BorderSide(color: AppColors.border),
                ),
                child: ListTile(
                  dense: true,
                  title: Text(c['name'].toString().replaceAll('.cht', ''),
                      style: const TextStyle(color: AppColors.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                  subtitle: Text(c['folder'].toString(),
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
                  trailing: const Icon(Icons.download_rounded, color: Colors.greenAccent),
                  onTap: _busy ? null : () => _install(c),
                ),
              ),
            ),
        ],
      );
    }

    if (_cheats.isEmpty) return _message(Icons.search_off_rounded, 'Le fichier de codes de ce jeu est vide.', AppColors.textMuted);
    if (_ra != _RaState.ready) {
      return _raNotReady(_ra, () async {
        setState(() => _busy = true);
        await _enableRaCommands(widget.ssh);
        if (mounted) setState(() { _busy = false; _ra = _RaState.needRestart; });
      }, _busy);
    }
    final on = _cheatOn[_session] ?? const [];
    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      children: [
        const Text('Chaque code s\'active ou se désactive tout de suite dans le jeu (un message s\'affiche sur la TV). Si tu changes les codes depuis le menu de RetroArch, la liste ici peut se décaler.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 12, height: 1.35)),
        const SizedBox(height: 8),
        for (var i = 0; i < _cheats.length; i++)
          SwitchListTile(
            dense: true,
            value: i < on.length && on[i],
            onChanged: _busy ? null : (_) => _toggle(i),
            title: Text(_cheats[i]['desc'].toString(),
                style: const TextStyle(color: AppColors.text, fontSize: 13.5)),
          ),
      ],
    );
  }

  Widget _relaunchPrompt() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.restart_alt_rounded, size: 40, color: Colors.greenAccent),
            const SizedBox(height: 12),
            const Text('Les codes seront chargés au prochain lancement du jeu. Relancer maintenant ? La progression non sauvegardée sera perdue.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13.5, height: 1.4)),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: _busy ? null : _relaunch,
              icon: const Icon(Icons.restart_alt_rounded, size: 18),
              label: const Text('Relancer le jeu'),
            ),
          ]),
        ),
      );
}

/// Script Batocera : type de shader attendu par le pilote vidéo, shader en
/// cours (option --set-shader du processus) et liste des préréglages.
const _shadersScript = r'''
import os, re, json, glob
drv = ''
try:
    for l in open('/userdata/system/configs/retroarch/retroarchcustom.cfg', encoding='utf-8', errors='replace'):
        m = re.match(r'\s*video_driver\s*=\s*"?(\w+)', l)
        if m:
            drv = m.group(1)
except Exception:
    pass
ext = '.slangp' if drv in ('glcore', 'vulkan') else '.glslp'
cur = ''
try:
    pid = os.popen('pidof retroarch').read().split()[0]
    args = open('/proc/%s/cmdline' % pid, 'rb').read().decode('utf-8', 'replace').split('\0')
    if '--set-shader' in args:
        cur = args[args.index('--set-shader') + 1]
except Exception:
    pass
items = []
for root, label in (('/userdata/shaders', 'user'), ('/usr/share/batocera/shaders', 'batocera')):
    for f in glob.glob(os.path.join(root, '**', '*' + ext), recursive=True):
        rel = os.path.relpath(f, root)
        if rel.count(os.sep) > 3:
            continue
        items.append({'path': f, 'rel': rel[:-len(ext)], 'src': label})
items.sort(key=lambda x: (x['src'] != 'user', x['rel'].lower()))
print(json.dumps({'driver': drv, 'ext': ext, 'current': cur, 'items': items[:1500]}))
''';

class RunningShadersSheet extends StatefulWidget {
  final SshService ssh;
  final String gameName;
  const RunningShadersSheet({super.key, required this.ssh, required this.gameName});

  static Future<void> show(BuildContext context, {required SshService ssh, required String gameName}) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (_) => RunningShadersSheet(ssh: ssh, gameName: gameName),
    );
  }

  @override
  State<RunningShadersSheet> createState() => _RunningShadersSheetState();
}

/// Shader choisi depuis l'appli, par lancement de RetroArch (PID)
final Map<String, String> _shaderChosen = {};

class _RunningShadersSheetState extends State<RunningShadersSheet> {
  bool _loading = true;
  bool _busy = false;
  String? _error;
  _RaState _ra = _RaState.unsupported;
  String _session = '';
  String _current = '';
  List<Map<String, dynamic>> _items = [];
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      _ra = await _raCommandsState(widget.ssh);
      _session = (await _run(widget.ssh, 'pidof retroarch 2>/dev/null')).trim();
      final out = await _run(widget.ssh, _pyRun(_shadersScript, const []));
      final data = jsonDecode(out.substring(out.indexOf('{'))) as Map<String, dynamic>;
      _items = (data['items'] as List).cast<Map<String, dynamic>>();
      _current = _shaderChosen[_session] ?? (data['current'] ?? '').toString();
    } catch (_) {
      _error = 'Impossible de lire les shaders.';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _set(String path) async {
    setState(() => _busy = true);
    try {
      await _raBatch(widget.ssh, ['SET_SHADER $path']);
      _shaderChosen[_session] = path;
      _current = path;
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _toggle() async {
    setState(() => _busy = true);
    try {
      await _raBatch(widget.ssh, const ['SHADER_TOGGLE']);
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => Column(children: [
        _SheetHeader(
          icon: Icons.tv_rounded,
          color: Colors.purpleAccent,
          title: 'Shaders',
          subtitle: widget.gameName,
          actions: [
            IconButton(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded, size: 20, color: AppColors.textMuted),
            ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(child: _body(scroll)),
      ]),
    );
  }

  Widget _body(ScrollController scroll) {
    if (_loading) return const SkeletonList(count: 6);
    if (_error != null) return _message(Icons.error_outline_rounded, _error!, AppColors.danger);
    if (_ra != _RaState.ready) {
      return _raNotReady(_ra, () async {
        setState(() => _busy = true);
        await _enableRaCommands(widget.ssh);
        if (mounted) setState(() { _busy = false; _ra = _RaState.needRestart; });
      }, _busy);
    }
    final q = _query.toLowerCase();
    final shown = q.isEmpty
        ? _items
        : _items.where((i) => i['rel'].toString().toLowerCase().contains(q)).toList();
    final accent = Theme.of(context).colorScheme.primary;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Row(children: [
          Expanded(
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              style: const TextStyle(color: AppColors.text, fontSize: 14),
              decoration: const InputDecoration(
                hintText: 'Rechercher (crt, sharp, lcd…)',
                prefixIcon: Icon(Icons.search_rounded, size: 18),
                isDense: true,
              ),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
            onPressed: _busy ? null : _toggle,
            child: const Text('Activer / couper'),
          ),
        ]),
      ),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Text('Appliqué tout de suite, pour cette partie seulement : au prochain lancement, le shader réglé dans Batocera revient.',
            style: TextStyle(color: AppColors.textMuted, fontSize: 11.5, height: 1.35)),
      ),
      Expanded(
        child: shown.isEmpty
            ? _message(Icons.search_off_rounded, 'Aucun shader trouvé.', AppColors.textMuted)
            : ListView.builder(
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
                itemCount: shown.length,
                itemBuilder: (_, i) {
                  final it = shown[i];
                  final path = it['path'].toString();
                  final selected = path == _current;
                  final rel = it['rel'].toString();
                  final slash = rel.lastIndexOf('/');
                  return ListTile(
                    dense: true,
                    selected: selected,
                    selectedTileColor: accent.withValues(alpha: 0.10),
                    leading: Icon(selected ? Icons.check_circle_rounded : Icons.blur_on_rounded,
                        size: 20, color: selected ? accent : AppColors.textMuted),
                    title: Text(slash >= 0 ? rel.substring(slash + 1) : rel,
                        style: TextStyle(
                            color: selected ? accent : AppColors.text,
                            fontSize: 13.5,
                            fontWeight: selected ? FontWeight.w700 : FontWeight.w500)),
                    subtitle: Text(
                        '${slash >= 0 ? rel.substring(0, slash) : ''}${it['src'] == 'user' ? '  · perso' : ''}',
                        style: const TextStyle(color: AppColors.textMuted, fontSize: 11)),
                    onTap: _busy ? null : () => _set(path),
                  );
                },
              ),
      ),
    ]);
  }
}
