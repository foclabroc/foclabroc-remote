import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/ssh_service.dart';
import '../theme/app_theme.dart';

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
  const RaAchievement({
    required this.title,
    required this.description,
    required this.points,
    required this.badgeUrl,
    required this.earned,
  });
}

class RaProgress {
  final List<RaAchievement> achievements; // débloqués d'abord
  final bool hardcore;
  final String source; // 'es', 'token' ou 'web'
  const RaProgress(this.achievements, this.hardcore, this.source);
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
  final conf = await _batoceraConf(ssh, [
    'global.retroachievements.username',
    'global.retroachievements.token',
    'global.retroachievements.hardcore',
  ]);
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
  final prefs = await SharedPreferences.getInstance();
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
    final map = raw is Map ? raw.values.cast<Map<String, dynamic>>().toList() : <Map<String, dynamic>>[];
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
      .where((a) => '${a['Flags']}' == '3')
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
  final _keyCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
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
    if (!mounted) return;
    setState(() { _result = r; _loading = false; });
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
    if (_loading) return const Center(child: CircularProgressIndicator());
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
        const SizedBox(height: 12),
        for (final a in p.achievements) _AchievementTile(a),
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
  const _AchievementTile(this.a);

  @override
  Widget build(BuildContext context) {
    return Opacity(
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
    if (_loading) return const Center(child: CircularProgressIndicator());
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
