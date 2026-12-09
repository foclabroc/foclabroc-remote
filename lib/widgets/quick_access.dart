import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/app_state.dart';
import '../services/ssh_service.dart';
import '../theme/app_theme.dart';
import 'ui_kit.dart';
import '../services/machine_store.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Jeux épinglés (écran Connexion) et thème d'EmulationStation (onglet Système)
// ═══════════════════════════════════════════════════════════════════════════

/// Commande SSH directe (sans bash -l), sortie UTF-8.
Future<String> _run(SshService ssh, String cmd) async {
  final client = ssh.client;
  if (client == null || !ssh.isConnected) throw Exception('Non connecté');
  final session = await client.execute(cmd);
  final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
  await session.done;
  return utf8.decode(bytes, allowMalformed: true).trim();
}

String _shQ(String s) => "'${s.replaceAll("'", "'\\''")}'";

Future<bool> _gameRunning(SshService ssh) async =>
    (await _runningGamePath(ssh)) != null;

/// Chemin du jeu en cours ('' si un jeu tourne sans chemin connu),
/// null si aucun jeu ne tourne.
Future<String?> _runningGamePath(SshService ssh) async {
  final r = await _run(ssh, 'curl -s --max-time 5 http://127.0.0.1:1234/runningGame');
  if (r.isEmpty || r.contains('"msg"')) return null;
  try {
    final m = jsonDecode(r);
    if (m is Map) return (m['path'] ?? '').toString();
  } catch (_) {}
  return '';
}

/// Lance un jeu par l'API d'ES (ferme d'abord le jeu en cours s'il y en a un).
Future<void> launchGameByPath(BuildContext context, String path, String name) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  try {
    final running = await _runningGamePath(state.ssh);
    if (running != null && running.isNotEmpty && running == path) {
      // Déjà lancé : on ne le ferme pas pour le relancer
      messenger.showSnackBar(SnackBar(content: Text('Déjà en cours : $name')));
      return;
    }
    if (running != null) {
      messenger.showSnackBar(const SnackBar(content: Text('Fermeture du jeu en cours...')));
      await _run(state.ssh, 'curl -s http://127.0.0.1:1234/emukill');
      await Future.delayed(const Duration(seconds: 2));
    }
    state.markLaunchingGame(); // bloque la finalisation des pending pendant le launch
    await _run(state.ssh, 'curl -s -X POST http://127.0.0.1:1234/launch -d ${_shQ(path)}');
    messenger.showSnackBar(SnackBar(content: Text('Lancement : $name')));
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('$e'), backgroundColor: AppColors.danger));
  }
}

// ─── Jeux épinglés ──────────────────────────────────────────────────────────

/// Jeux épinglés (4 max), gardés sur le téléphone.
class PinnedGames {
  PinnedGames._();
  static const max = 4;
  static String get _key => MachineStore.prefKey('pinned_games');
  static final ValueNotifier<List<Map<String, String>>> items = ValueNotifier(const []);
  static bool _loaded = false;

  static String _loadedFor = '';

  static Future<void> load() async {
    await MachineStore.init();
    if (_loaded && _loadedFor == MachineStore.activeId) return;
    if (!_loaded) MachineStore.active.addListener(() => load());
    _loaded = true;
    _loadedFor = MachineStore.activeId;
    items.value = const [];
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_key) ?? const [];
      items.value = raw
          .map((s) => Map<String, String>.from(jsonDecode(s) as Map))
          .where((m) => (m['path'] ?? '').isNotEmpty)
          .toList();
    } catch (_) {}
  }

  static Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, items.value.map(jsonEncode).toList());
  }

  static bool isPinned(String path) => items.value.any((g) => g['path'] == path);

  /// Épingle ou désépingle. Renvoie false si la liste est pleine.
  static Future<bool> toggle(Map game) async {
    await load();
    final path = (game['path'] ?? '').toString();
    if (path.isEmpty) return false;
    if (isPinned(path)) {
      items.value = items.value.where((g) => g['path'] != path).toList();
    } else {
      if (items.value.length >= max) return false;
      items.value = [
        ...items.value,
        {
          'path': path,
          'name': (game['name'] ?? '').toString(),
          'system': (game['_systemFullname'] ?? game['systemName'] ?? game['_systemName'] ?? '').toString(),
        },
      ];
    }
    await _save();
    return true;
  }

  static Future<void> remove(String path) async {
    items.value = items.value.where((g) => g['path'] != path).toList();
    await _save();
  }
}

/// Bouton « épingler » pour la barre de la fiche d'un jeu.
class PinGameButton extends StatefulWidget {
  final Map game;
  const PinGameButton({super.key, required this.game});

  @override
  State<PinGameButton> createState() => _PinGameButtonState();
}

class _PinGameButtonState extends State<PinGameButton> {
  @override
  void initState() {
    super.initState();
    PinnedGames.load().then((_) { if (mounted) setState(() {}); });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: PinnedGames.items,
      builder: (context, _, __) {
        final pinned = PinnedGames.isPinned((widget.game['path'] ?? '').toString());
        return IconButton(
          tooltip: pinned ? 'Désépingler' : 'Épingler sur l\'écran Connexion',
          icon: Icon(pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
              color: pinned ? AppColors.accent : Colors.white54, size: 20),
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            final ok = await PinnedGames.toggle(widget.game);
            messenger.showSnackBar(SnackBar(
              content: Text(!ok
                  ? '4 jeux épinglés maximum : désépingles-en un depuis l\'écran Connexion (appui long).'
                  : (pinned ? 'Désépinglé' : 'Épinglé sur l\'écran Connexion')),
            ));
          },
        );
      },
    );
  }
}

/// Section « Jeux épinglés » de l'écran Connexion (visible si connecté).
class PinnedGamesSection extends StatefulWidget {
  const PinnedGamesSection({super.key});

  @override
  State<PinnedGamesSection> createState() => _PinnedGamesSectionState();
}

class _PinnedGamesSectionState extends State<PinnedGamesSection> {
  // Chemin du jeu en cours sur Batocera (vérifié toutes les 5 s) : sa tuile
  // est grisée et marquée « en cours » au lieu de relancer le jeu.
  String? _runningPath;
  Timer? _poll;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    PinnedGames.load().then((_) { if (mounted) setState(() {}); });
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshRunning());
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _refreshRunning());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refreshRunning() async {
    if (_polling || !mounted) return;
    if (!TickerMode.of(context)) return; // onglet caché
    if (PinnedGames.items.value.isEmpty) return;
    _polling = true;
    try {
      final ssh = context.read<AppState>().ssh;
      if (!ssh.isConnected) return;
      final path = await _runningGamePath(ssh);
      if (mounted && path != _runningPath) setState(() => _runningPath = path);
    } catch (_) {
    } finally {
      _polling = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Map<String, String>>>(
      valueListenable: PinnedGames.items,
      builder: (context, games, _) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionLabel('Jeux épinglés',
              icon: Icons.push_pin_rounded,
              trailing: Text('${games.length} / ${PinnedGames.max}',
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 12, fontWeight: FontWeight.w600))),
          if (games.isEmpty)
            const UiCard(
              padding: EdgeInsets.all(14),
              child: Text('Épingle jusqu\'à 4 jeux depuis leur fiche (icône punaise) pour les lancer d\'ici en un geste.',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.4)),
            )
          else
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.75,
              children: [for (final g in games) _tile(g)],
            ),
        ]);
      },
    );
  }

  Widget _tile(Map<String, String> g) {
    final isRunning = (_runningPath ?? '').isNotEmpty && _runningPath == g['path'];
    final m = RegExp(r'^/userdata/roms/([^/]+)/').firstMatch(g['path'] ?? '');
    final tint = systemTint(m?.group(1) ?? (g['system'] ?? ''));
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: isRunning ? AppColors.success.withValues(alpha: 0.5) : AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Ink(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [tint, Color.alphaBlend(Colors.black.withValues(alpha: 0.55), tint)],
          ),
        ),
        child: InkWell(
          onTap: isRunning
              ? null
              : () async {
                  await launchGameByPath(context, g['path']!, g['name'] ?? '');
                  // Le jeu met quelques secondes à démarrer
                  Future.delayed(const Duration(seconds: 6), _refreshRunning);
                },
          onLongPress: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Désépingler ce jeu ?'),
                content: Text(g['name'] ?? ''),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
                  ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Désépingler')),
                ],
              ),
            );
            if (ok == true) PinnedGames.remove(g['path']!);
          },
          child: Stack(children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black.withValues(alpha: 0.7)],
                    stops: const [0.2, 1.0],
                  ),
                ),
              ),
            ),
            if (isRunning)
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text('EN COURS',
                      style: TextStyle(color: Color(0xFF062B10), fontSize: 10, fontWeight: FontWeight.w800)),
                ),
              ),
            Positioned(
              left: 10,
              right: 46,
              bottom: 9,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(g['name'] ?? '',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700, height: 1.2)),
                Text(g['system'] ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 11)),
              ]),
            ),
            Positioned(
              right: 8,
              bottom: 8,
              child: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: isRunning ? Colors.white.withValues(alpha: 0.15) : AppColors.accent,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

// ─── Thème d'EmulationStation ───────────────────────────────────────────────

/// Liste les thèmes installés (mêmes dossiers qu'ES) et le thème actuel.
const _themesListScript = r'''
import os, json, xml.etree.ElementTree as ET
roots = ['/userdata/themes', '/usr/share/emulationstation/themes',
         '/userdata/system/configs/emulationstation/themes']
themes = {}
for r in roots:
    if not os.path.isdir(r):
        continue
    for n in sorted(os.listdir(r), key=str.lower):
        p = os.path.join(r, n)
        if n.startswith('.') or not os.path.isdir(p) or n in themes:
            continue
        prev = ''
        for c in ('preview.png', 'preview.jpg', 'screenshot.png', 'screenshot.jpg',
                  'theme.png', 'theme.jpg', 'logo.png'):
            if os.path.isfile(os.path.join(p, c)):
                prev = os.path.join(p, c)
                break
        themes[n] = {'name': n, 'user': r.startswith('/userdata'), 'preview': prev}
cur = ''
try:
    root = ET.parse('/userdata/system/configs/emulationstation/es_settings.cfg').getroot()
    for s in root.iter('string'):
        if s.get('name') == 'ThemeSet':
            cur = s.get('value') or ''
except Exception:
    pass
# catalogue des thèmes de Batocera (même adresse que l'installateur d'ES)
conf = {}
try:
    for l in open('/userdata/system/batocera.conf', encoding='utf-8', errors='replace'):
        if l.startswith(('global.themes.url=', 'global.updates.url=')):
            k, v = l.strip().split('=', 1)
            conf[k] = v
except Exception:
    pass
catalog = conf.get('global.themes.url') or \
    (conf.get('global.updates.url') or 'https://updates.batocera.org').rstrip('/') + '/themes.json'
print(json.dumps({'current': cur, 'catalog': catalog,
                  'themes': sorted(themes.values(), key=lambda t: t['name'].lower())}))
''';

/// Écrit ThemeSet dans es_settings.cfg (écriture atomique).
const _themeApplyScript = r'''
import sys, os, xml.etree.ElementTree as ET
P = '/userdata/system/configs/emulationstation/es_settings.cfg'
name = sys.argv[1]
try:
    tree = ET.parse(P)
    root = tree.getroot()
except Exception:
    root = ET.Element('config')
    tree = ET.ElementTree(root)
node = None
for s in root.iter('string'):
    if s.get('name') == 'ThemeSet':
        node = s
if node is None:
    node = ET.SubElement(root, 'string', {'name': 'ThemeSet'})
node.set('value', name)
tmp = P + '.foclabroc.tmp'
tree.write(tmp, encoding='utf-8', xml_declaration=True)
os.replace(tmp, P)
print('OK')
''';

String _py(String script, [List<String> args = const []]) =>
    'echo ${base64.encode(utf8.encode(script))} | base64 -d > /tmp/.foclabroc_theme.py && '
    'python3 /tmp/.foclabroc_theme.py ${args.map(_shQ).join(' ')} 2>&1; rm -f /tmp/.foclabroc_theme.py';

/// Carte de l'onglet Système : ouvre le choix du thème.
class EsThemeCard extends StatelessWidget {
  final SshService ssh;
  const EsThemeCard({super.key, required this.ssh});

  @override
  Widget build(BuildContext context) {
    return UiCard(
      padding: const EdgeInsets.all(4),
      child: RowTile(
        icon: Icons.palette_rounded,
        color: UiColors.purple,
        iconSize: 36,
        title: 'Thème EmulationStation',
        subtitle: 'Changer le thème de l\'interface',
        onTap: () => showModalBottomSheet<void>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          builder: (_) => _ThemeSheet(ssh: ssh),
        ),
      ),
    );
  }
}

class _ThemeSheet extends StatefulWidget {
  final SshService ssh;
  const _ThemeSheet({required this.ssh});

  @override
  State<_ThemeSheet> createState() => _ThemeSheetState();
}

/// Installe un thème du catalogue comme l'installateur d'ES : archive zip de
/// la branche par défaut du dépôt GitHub, extraite dans /userdata/themes/<dépôt>.
/// Tourne en arrière-plan sur Batocera et écrit sa progression dans un fichier.
const _themeInstallScript = r"""
import os, sys, json, shutil, zipfile, urllib.request, time
url, size_mb = sys.argv[1].rstrip('/'), float(sys.argv[2] or 0)
P = '/tmp/.foclabroc_theme_install.json'
def st(**k):
    k['t'] = time.time()
    tmp = P + '.tmp'
    with open(tmp, 'w') as f:
        f.write(json.dumps(k))
    os.replace(tmp, P)
root = '/userdata/themes'
work = os.path.join(root, '.tmp_foclabroc')
repo = url.split('/')[-1]
UA = {'User-Agent': 'foclabroc-remote'}
try:
    st(state='prepare')
    branch = 'master'
    api = url.replace('https://github.com/', 'https://api.github.com/repos/')
    if api != url:
        try:
            with urllib.request.urlopen(urllib.request.Request(api, headers=UA), timeout=15) as r:
                branch = json.loads(r.read().decode()).get('default_branch') or 'master'
        except Exception:
            pass
    shutil.rmtree(work, ignore_errors=True)
    os.makedirs(work)
    z = os.path.join(work, repo + '.zip')
    req = urllib.request.Request(url + '/archive/' + branch + '.zip', headers=UA)
    with urllib.request.urlopen(req, timeout=30) as r, open(z, 'wb') as f:
        total = int(r.headers.get('Content-Length') or 0) or int(size_mb * 1024 * 1024)
        done, last = 0, 0
        while True:
            b = r.read(256 * 1024)
            if not b:
                break
            f.write(b)
            done += len(b)
            if time.time() - last > 0.5:
                st(state='download', done=done, total=total)
                last = time.time()
    st(state='extract', done=done, total=total)
    with zipfile.ZipFile(z) as zf:
        zf.extractall(work)
    os.remove(z)
    src = os.path.join(work, repo + '-' + branch.replace('/', '-'))
    if not os.path.isdir(src):
        dirs = [d for d in os.listdir(work) if os.path.isdir(os.path.join(work, d))]
        if len(dirs) != 1:
            raise Exception('archive inattendue')
        src = os.path.join(work, dirs[0])
    dst = os.path.join(root, repo)
    shutil.rmtree(dst, ignore_errors=True)
    shutil.rmtree(dst + '-master', ignore_errors=True)
    shutil.move(src, dst)
    shutil.rmtree(work, ignore_errors=True)
    st(state='done', folder=repo)
except Exception as e:
    shutil.rmtree(work, ignore_errors=True)
    st(state='error', error=str(e))
""";

class _ThemeSheetState extends State<_ThemeSheet> {
  List<Map<String, dynamic>> _themes = [];
  String _current = '';
  bool _loading = true;
  bool _applying = false;
  String? _error;
  final Map<String, Uint8List?> _previews = {};
  // Catalogue Batocera (themes.json) : thème, auteur, dépôt, taille, capture
  List<Map<String, dynamic>> _catalog = [];
  bool _catalogLoading = false;
  String? _catalogError;
  // nom de dossier installé (minuscules) → URL de la capture du catalogue
  final Map<String, String> _webPreviews = {};
  final _catalogScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _catalogScroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final out = await _run(widget.ssh, _py(_themesListScript));
      final data = jsonDecode(out) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _current = (data['current'] ?? '').toString();
        _themes = (data['themes'] as List).cast<Map<String, dynamic>>();
        _loading = false;
      });
      final catalog = (data['catalog'] ?? '').toString();
      if (catalog.startsWith('http') && _catalog.isEmpty) _loadCatalog(catalog);
      for (final t in _themes) {
        final p = (t['preview'] ?? '').toString();
        if (p.isEmpty || _previews.containsKey(p)) continue;
        _previews[p] = null;
        widget.ssh.downloadFile(p).then((b) {
          if (mounted) setState(() => _previews[p] = b);
        }).catchError((_) {});
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = 'Impossible de lire les thèmes installés.'; });
    }
  }

  /// Lit le catalogue depuis le téléphone (même source que l'installateur
  /// d'ES). Correspondance avec les dossiers installés comme ES : nom du dépôt,
  /// dépôt + « -master », ou nom du thème.
  Future<void> _loadCatalog(String url) async {
    setState(() { _catalogLoading = true; _catalogError = null; });
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', 'foclabroc-remote');
      final resp = await req.close().timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode}');
      final data = jsonDecode(await resp.transform(utf8.decoder).join()) as Map<String, dynamic>;
      final base = url.substring(0, url.lastIndexOf('/'));
      final items = <Map<String, dynamic>>[];
      final map = <String, String>{};
      for (final item in (data['data'] as List? ?? const []).cast<Map<String, dynamic>>()) {
        final shot = (item['screenshot'] ?? '').toString();
        final img = shot.isEmpty ? '' : (shot.startsWith('http') ? shot : '$base/$shot');
        final repoUrl = (item['theme_url'] ?? '').toString().replaceAll(RegExp(r'/+$'), '');
        final repo = repoUrl.split('/').last;
        final name = (item['theme'] ?? '').toString();
        items.add({...item, '_img': img, '_repo': repo, '_url': repoUrl, '_name': name});
        if (img.isEmpty) continue;
        for (final k in [repo.toLowerCase(), '${repo.toLowerCase()}-master', name.toLowerCase()]) {
          if (k.isNotEmpty) map.putIfAbsent(k, () => img);
        }
      }
      items.sort((a, b) => a['_name'].toString().toLowerCase().compareTo(b['_name'].toString().toLowerCase()));
      if (mounted) setState(() { _catalog = items; _webPreviews.addAll(map); _catalogLoading = false; });
    } catch (e) {
      if (mounted) setState(() { _catalogLoading = false; _catalogError = 'Catalogue Batocera injoignable (pas d\'internet sur le téléphone ?).'; });
    } finally {
      client.close();
    }
  }

  /// Dossier installé correspondant à une entrée du catalogue (ou null)
  Map<String, dynamic>? _installedFor(Map<String, dynamic> item) {
    final keys = {
      item['_repo'].toString().toLowerCase(),
      '${item['_repo'].toString().toLowerCase()}-master',
      item['_name'].toString().toLowerCase(),
    };
    for (final t in _themes) {
      if (keys.contains(t['name'].toString().toLowerCase())) return t;
    }
    return null;
  }

  Future<void> _apply(String name) async {
    if (name == _current) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      // Changer de thème redémarre ES : impossible pendant une partie
      if (await _gameRunning(widget.ssh)) {
        messenger.showSnackBar(const SnackBar(content: Text('Quitte le jeu en cours avant de changer de thème (EmulationStation va redémarrer).')));
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Appliquer « $name » ?'),
        content: const Text('EmulationStation va redémarrer avec ce thème (quelques secondes).'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Appliquer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _applying = true);
    var success = false;
    try {
      final out = await _run(widget.ssh, _py(_themeApplyScript, [name]));
      if (out.contains('OK')) {
        // Redémarrage brutal d'ES (comme son bouton « Redémarrer ») : il relit
        // es_settings.cfg sans réécrire le fichier avec l'ancien thème.
        await _run(widget.ssh, 'batocera-es-swissknife --restart >/dev/null 2>&1');
        success = true;
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() { _applying = false; if (success) _current = name; });
    messenger.showSnackBar(SnackBar(
      content: Text(success ? 'Thème appliqué : EmulationStation redémarre…' : 'Impossible d\'appliquer le thème.'),
      backgroundColor: success ? AppColors.surfaceHigh : AppColors.danger,
    ));
  }

  /// Installe (ou réinstalle) un thème du catalogue, avec progression.
  Future<void> _install(Map<String, dynamic> item) async {
    final url = item['_url'].toString();
    final repo = item['_repo'].toString();
    if (!url.startsWith('https://') || repo.isEmpty || repo.contains('..')) return;
    final messenger = ScaffoldMessenger.of(context);
    final size = (item['size'] ?? 0).toString();
    try {
      await _run(widget.ssh,
          'rm -f /tmp/.foclabroc_theme_install.json; '
          'echo ${base64.encode(utf8.encode(_themeInstallScript))} | base64 -d > /tmp/.foclabroc_theme_install.py && '
          'setsid python3 /tmp/.foclabroc_theme_install.py ${_shQ(url)} ${_shQ(size)} '
          '</dev/null >/dev/null 2>&1 &');
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e'), backgroundColor: AppColors.danger));
      return;
    }
    if (!mounted) return;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _InstallProgressDialog(ssh: widget.ssh, name: item['_name'].toString()),
    );
    if (!mounted) return;
    if (result?['state'] == 'background') {
      messenger.showSnackBar(const SnackBar(content: Text('L\'installation continue sur Batocera. Actualise la liste dans un moment.')));
      return;
    }
    final ok = result?['state'] == 'done';
    messenger.showSnackBar(SnackBar(
      content: Text(ok ? 'Thème installé. Touche-le dans « Installés » pour l\'appliquer.' : 'Échec de l\'installation : ${result?['error'] ?? ''}'),
      backgroundColor: ok ? AppColors.surfaceHigh : AppColors.danger,
    ));
    if (ok) await _load();
  }

  Future<void> _uninstall(Map<String, dynamic> item, String folder) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer ce thème ?'),
        content: Text('${item['_name']}\n\nLe dossier du thème sera supprimé de /userdata/themes.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    var success = false;
    try {
      // seulement dans /userdata/themes (jamais les thèmes fournis avec Batocera)
      final out = await _run(widget.ssh,
          'd=/userdata/themes/${_shQ(folder)}; [ -d "\$d" ] && rm -rf -- "\$d" && echo OK');
      success = out.contains('OK');
    } catch (_) {}
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(
      content: Text(success ? 'Thème supprimé.' : 'Impossible de supprimer ce thème.'),
      backgroundColor: success ? AppColors.surfaceHigh : AppColors.danger,
    ));
    if (success) await _load();
  }

  Future<void> _showCatalogItem(Map<String, dynamic> item) async {
    final installed = _installedFor(item);
    final folder = installed?['name']?.toString();
    final isCurrent = folder != null && folder == _current;
    final canRemove = installed != null && installed['user'] == true && !isCurrent;
    final img = item['_img'].toString();
    final size = int.tryParse('${item['size'] ?? 0}') ?? 0;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        contentPadding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
        clipBehavior: Clip.antiAlias,
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (img.isNotEmpty)
              AspectRatio(
                aspectRatio: 16 / 9,
                child: Image.network(img, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(color: Colors.black26)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item['_name'].toString(),
                    style: const TextStyle(color: AppColors.text, fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                if ((item['author'] ?? '').toString().isNotEmpty)
                  Text('par ${item['author']}',
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                const SizedBox(height: 4),
                Text([
                  if (size > 0) '$size Mo',
                  if ((item['last_update'] ?? '').toString().isNotEmpty) 'mis à jour le ${item['last_update']}',
                ].join(' · '), style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                const SizedBox(height: 10),
                if (installed != null)
                  Row(children: [
                    Icon(isCurrent ? Icons.check_circle_rounded : Icons.download_done_rounded,
                        size: 16, color: AppColors.success),
                    const SizedBox(width: 6),
                    Text(isCurrent ? 'Thème actuel' : 'Installé',
                        style: const TextStyle(color: AppColors.success, fontSize: 13, fontWeight: FontWeight.w600)),
                  ]),
              ]),
            ),
          ]),
        ),
        actions: [
          if (canRemove)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'remove'),
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
              child: const Text('Supprimer'),
            ),
          if (installed != null)
            TextButton(onPressed: () => Navigator.pop(ctx, 'install'), child: const Text('Réinstaller')),
          if (installed != null && !isCurrent)
            ElevatedButton(onPressed: () => Navigator.pop(ctx, 'apply'), child: const Text('Appliquer')),
          if (installed == null)
            ElevatedButton.icon(
              onPressed: () => Navigator.pop(ctx, 'install'),
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Installer'),
            ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'install': await _install(item);
      case 'remove': await _uninstall(item, folder!);
      case 'apply': await _apply(folder!);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.9,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => Column(children: [
          const SizedBox(height: 8),
          Container(
            width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 4, 0),
            child: Row(children: [
              const Icon(Icons.palette_rounded, color: Colors.purpleAccent),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Thème EmulationStation',
                    style: TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              IconButton(
                onPressed: _loading || _applying ? null : _load,
                icon: const Icon(Icons.refresh_rounded, size: 20, color: AppColors.textMuted),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.textMuted),
              ),
            ]),
          ),
          TabBar(tabs: [
            Tab(text: 'Installés (${_themes.length})'),
            Tab(text: 'Catalogue${_catalog.isEmpty ? '' : ' (${_catalog.length})'}'),
          ]),
          if (_applying) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: TabBarView(children: [
              _installedGrid(scroll),
              _catalogGrid(),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _installedGrid(ScrollController scroll) {
    if (_loading) return const SkeletonGrid(count: 9, padding: EdgeInsets.fromLTRB(4, 4, 4, 16));
    if (_error != null) {
      return Center(child: Text(_error!, style: const TextStyle(color: AppColors.textSecondary)));
    }
    return GridView.builder(
      controller: scroll,
      padding: const EdgeInsets.all(14),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.25,
      ),
      itemCount: _themes.length,
      itemBuilder: (_, i) => _themeTile(_themes[i]),
    );
  }

  Widget _catalogGrid() {
    if (_catalogLoading) return const SkeletonGrid(count: 9, padding: EdgeInsets.fromLTRB(4, 4, 4, 16));
    if (_catalogError != null || _catalog.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_catalogError ?? 'Catalogue vide.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary)),
        ),
      );
    }
    final accent = Theme.of(context).colorScheme.primary;
    return GridView.builder(
      controller: _catalogScroll,
      padding: const EdgeInsets.all(14),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.15,
      ),
      itemCount: _catalog.length,
      itemBuilder: (_, i) {
        final item = _catalog[i];
        final installed = _installedFor(item);
        final isCurrent = installed != null && installed['name'] == _current;
        final img = item['_img'].toString();
        return Material(
          color: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            side: BorderSide(color: isCurrent ? accent : AppColors.border, width: isCurrent ? 2 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _applying ? null : () => _showCatalogItem(item),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(
                child: img.isEmpty
                    ? Container(color: Colors.black26)
                    : Image.network(img, fit: BoxFit.cover, gaplessPlayback: true,
                        cacheWidth: 400,
                        errorBuilder: (_, __, ___) => Container(color: Colors.black26)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(item['_name'].toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.text, fontSize: 12.5, fontWeight: FontWeight.w700)),
                      Text((item['author'] ?? '').toString(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.textMuted, fontSize: 10.5)),
                    ]),
                  ),
                  if (installed != null)
                    Icon(isCurrent ? Icons.check_circle_rounded : Icons.download_done_rounded,
                        size: 16, color: isCurrent ? accent : AppColors.success),
                ]),
              ),
            ]),
          ),
        );
      },
    );
  }

  Widget _themeTile(Map<String, dynamic> t) {
    final name = t['name'].toString();
    final selected = name == _current;
    final accent = Theme.of(context).colorScheme.primary;
    final preview = _previews[(t['preview'] ?? '').toString()];
    final web = _webPreviews[name.toLowerCase()];
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: BorderSide(color: selected ? accent : AppColors.border, width: selected ? 2 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _applying ? null : () => _apply(name),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: web != null
                ? Image.network(web, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: 400,
                    errorBuilder: (_, __, ___) => preview != null
                        ? Image.memory(preview, fit: BoxFit.cover)
                        : Container(color: Colors.black26))
                : preview != null
                    ? Image.memory(preview, fit: BoxFit.cover, gaplessPlayback: true)
                    : Container(
                        color: Colors.black26,
                        alignment: Alignment.center,
                        child: Icon(Icons.wallpaper_rounded,
                            color: selected ? accent : Colors.white24, size: 30),
                      ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
            child: Row(children: [
              Expanded(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: selected ? accent : AppColors.text,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700)),
              ),
              if (selected) Icon(Icons.check_circle_rounded, size: 16, color: accent),
              if (!selected && t['user'] == true)
                const Text('perso', style: TextStyle(color: AppColors.textMuted, fontSize: 10)),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Suit l'installation en lisant le fichier de progression écrit sur Batocera.
class _InstallProgressDialog extends StatefulWidget {
  final SshService ssh;
  final String name;
  const _InstallProgressDialog({required this.ssh, required this.name});

  @override
  State<_InstallProgressDialog> createState() => _InstallProgressDialogState();
}

class _InstallProgressDialogState extends State<_InstallProgressDialog> {
  Map<String, dynamic> _st = const {'state': 'prepare'};
  bool _stop = false;

  @override
  void initState() {
    super.initState();
    _poll();
  }

  @override
  void dispose() {
    _stop = true;
    super.dispose();
  }

  Future<void> _poll() async {
    final started = DateTime.now();
    while (!_stop) {
      await Future.delayed(const Duration(seconds: 1));
      if (_stop || !mounted) return;
      try {
        final raw = await _run(widget.ssh, 'cat /tmp/.foclabroc_theme_install.json 2>/dev/null');
        if (raw.isNotEmpty) {
          final st = jsonDecode(raw) as Map<String, dynamic>;
          if (!mounted) return;
          setState(() => _st = st);
          if (st['state'] == 'done' || st['state'] == 'error') {
            Navigator.of(context).pop(st);
            return;
          }
        }
      } catch (_) {}
      if (DateTime.now().difference(started).inMinutes >= 20) {
        if (mounted) Navigator.of(context).pop(const {'state': 'error', 'error': 'timeout'});
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _st['state'];
    final done = (_st['done'] as num?)?.toDouble() ?? 0;
    final total = (_st['total'] as num?)?.toDouble() ?? 0;
    final value = state == 'download' && total > 0 ? (done / total).clamp(0.0, 1.0) : null;
    final label = switch (state) {
      'download' => 'Téléchargement…',
      'extract' => 'Extraction…',
      _ => 'Préparation…',
    };
    return AlertDialog(
      title: Text(widget.name),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(value: value, minHeight: 8),
        ),
        const SizedBox(height: 8),
        if (done > 0)
          Text(
            '${(done / 1048576).toStringAsFixed(1)}${total > 0 ? ' / ${(total / 1048576).toStringAsFixed(1)}' : ''} Mo',
            style: const TextStyle(color: AppColors.textMuted, fontSize: 12),
          ),
        const SizedBox(height: 6),
        const Text('Batocera télécharge le thème lui-même : tu peux masquer cette fenêtre.', style: TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
      ]),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(const {'state': 'background'}),
          child: const Text('Masquer'),
        ),
      ],
    );
  }
}
