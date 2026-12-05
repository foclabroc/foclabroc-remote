import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/app_state.dart';
import '../services/ssh_service.dart';
import '../theme/app_theme.dart';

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

Future<bool> _gameRunning(SshService ssh) async {
  final r = await _run(ssh, 'curl -s --max-time 5 http://127.0.0.1:1234/runningGame');
  return r.isNotEmpty && !r.contains('"msg"');
}

/// Lance un jeu par l'API d'ES (ferme d'abord le jeu en cours s'il y en a un).
Future<void> launchGameByPath(BuildContext context, String path, String name) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  try {
    if (await _gameRunning(state.ssh)) {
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
  static const _key = 'pinned_games';
  static final ValueNotifier<List<Map<String, String>>> items = ValueNotifier(const []);
  static bool _loaded = false;

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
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
  @override
  void initState() {
    super.initState();
    PinnedGames.load().then((_) { if (mounted) setState(() {}); });
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Map<String, String>>>(
      valueListenable: PinnedGames.items,
      builder: (context, games, _) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Row(children: [
              Icon(Icons.push_pin_rounded, color: AppColors.textMuted, size: 14),
              SizedBox(width: 6),
              Text('JEUX ÉPINGLÉS',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1)),
            ]),
            const SizedBox(height: 10),
            if (games.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: AppColors.border),
                ),
                child: const Text('Épingle jusqu\'à 4 jeux depuis leur fiche (icône punaise) pour les lancer d\'ici en un geste.',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.4)),
              )
            else
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 2.6,
                children: [for (final g in games) _tile(g)],
              ),
          ]),
        );
      },
    );
  }

  Widget _tile(Map<String, String> g) {
    final accent = Theme.of(context).colorScheme.primary;
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => launchGameByPath(context, g['path']!, g['name'] ?? ''),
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
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          child: Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(g['name'] ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(g['system'] ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 11)),
                ],
              ),
            ),
            Icon(Icons.play_circle_fill_rounded, color: accent, size: 26),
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
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          useRootNavigator: true,
          isScrollControlled: true,
          builder: (_) => _ThemeSheet(ssh: ssh),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: Colors.purpleAccent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Icon(Icons.palette_rounded, color: Colors.purpleAccent, size: 20),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Thème EmulationStation',
                    style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                SizedBox(height: 2),
                Text('Changer le thème de l\'interface', style: TextStyle(color: Colors.white38, fontSize: 11)),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white38),
          ]),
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

class _ThemeSheetState extends State<_ThemeSheet> {
  List<Map<String, dynamic>> _themes = [];
  String _current = '';
  bool _loading = true;
  bool _applying = false;
  String? _error;
  final Map<String, Uint8List?> _previews = {};
  // Aperçus du catalogue Batocera (comme l'installateur de thèmes d'ES),
  // par nom de dossier installé en minuscules → URL de la capture
  final Map<String, String> _webPreviews = {};

  /// Lit le catalogue (themes.json) depuis le téléphone : chaque thème y a une
  /// capture. Correspondance avec les dossiers installés comme ES : nom du
  /// dépôt git, nom du dépôt + « -master », ou nom du thème.
  Future<void> _loadCatalog(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', 'foclabroc-remote');
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return;
      final data = jsonDecode(await resp.transform(utf8.decoder).join()) as Map<String, dynamic>;
      final base = url.substring(0, url.lastIndexOf('/'));
      final map = <String, String>{};
      for (final item in (data['data'] as List? ?? const []).cast<Map<String, dynamic>>()) {
        final shot = (item['screenshot'] ?? '').toString();
        if (shot.isEmpty) continue;
        final img = shot.startsWith('http') ? shot : '$base/$shot';
        final repo = (item['theme_url'] ?? '').toString().replaceAll(RegExp(r'/+$'), '');
        final repoName = repo.split('/').last.toLowerCase();
        for (final k in [repoName, '$repoName-master', (item['theme'] ?? '').toString().toLowerCase()]) {
          if (k.isNotEmpty) map.putIfAbsent(k, () => img);
        }
      }
      if (mounted) setState(() => _webPreviews.addAll(map));
    } catch (_) {
      // pas d'internet : on garde les aperçus locaux
    } finally {
      client.close();
    }
  }

  @override
  void initState() {
    super.initState();
    _load();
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
      if (catalog.startsWith('http')) _loadCatalog(catalog);
      for (final t in _themes) {
        final p = (t['preview'] ?? '').toString();
        if (p.isEmpty) continue;
        widget.ssh.downloadFile(p).then((b) {
          if (mounted) setState(() => _previews[p] = b);
        }).catchError((_) {});
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = 'Impossible de lire les thèmes installés.'; });
    }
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

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.8,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => Column(children: [
        const SizedBox(height: 8),
        Container(
          width: 40, height: 4,
          decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 8),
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
        if (_applying) const LinearProgressIndicator(minHeight: 2),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Text(_error!, style: const TextStyle(color: AppColors.textSecondary)))
                  : GridView.builder(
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
                    ),
        ),
      ]),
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
                ? Image.network(web, fit: BoxFit.cover, gaplessPlayback: true,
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
