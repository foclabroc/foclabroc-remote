import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/ssh_service.dart';
import '../theme/app_theme.dart';
import 'ui_kit.dart';

// Options avancées d'un jeu (comme « Options avancées du jeu » d'ES) :
// la liste vient de es_features.cfg selon le système, l'émulateur et le cœur
// réellement utilisés ; les valeurs sont écrites dans batocera.conf sous la
// forme système["fichier"].option=valeur (retirées quand on repasse en Auto).

const _lang = 'fr';

const _script = r'''import sys, os, json, glob, gettext, xml.etree.ElementTree as ET
CONF = '/userdata/system/batocera.conf'
ESD = '/usr/share/emulationstation'
UCFG = '/userdata/system/configs/emulationstation'

def conf_lines():
    try:
        with open(CONF, encoding='utf-8', errors='replace') as f:
            return f.read().splitlines()
    except Exception:
        return []

def conf_map(lines):
    m = {}
    for l in lines:
        s = l.strip()
        if not s or s.startswith('#') or '=' not in s:
            continue
        k, v = s.split('=', 1)
        m[k.strip()] = v.strip()
    return m

def gkey(system, rom):
    return '%s["%s"]' % (system, os.path.basename(rom.rstrip('/')))

def do_set(system, rom, pairs):
    g = gkey(system, rom)
    lines = conf_lines()
    keys = {g + '.' + k: v for k, v in pairs}
    res = []
    for l in lines:
        s = l.strip()
        if '=' in s and not s.startswith('#') and s.split('=', 1)[0].strip() in keys:
            continue
        res.append(l)
    for k, v in keys.items():
        if v != '':
            res.append(k + '=' + v)
    tmp = CONF + '.foclabroc.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        f.write('\n'.join(res) + '\n')
    try:
        st = os.stat(CONF)
        os.chmod(tmp, st.st_mode & 0o777)
    except Exception:
        pass
    os.replace(tmp, CONF)
    out({'ok': True})

def translator(lang):
    if not lang or lang.startswith('en'):
        return lambda s: s
    pats = []
    for l in (lang, lang.split('_')[0]):
        pats += ['/usr/share/locale/%s/LC_MESSAGES/emulationstation2.mo' % l,
                 ESD + '/resources/locale/%s/emulationstation2.mo' % l,
                 ESD + '/resources/locale/%s/LC_MESSAGES/emulationstation2.mo' % l,
                 '/usr/share/locale/%s*/LC_MESSAGES/emulationstation2.mo' % l]
    for p in pats:
        for f in sorted(glob.glob(p)):
            try:
                with open(f, 'rb') as fh:
                    t = gettext.GNUTranslations(fh)
                return t.gettext
            except Exception:
                pass
    return lambda s: s

def systems_def(system):
    found = None
    files = [ESD + '/es_systems.cfg'] + sorted(glob.glob(UCFG + '/es_systems_*.cfg'))
    for f in files:
        try:
            root = ET.parse(f).getroot()
        except Exception:
            continue
        for s in root.iter('system'):
            if (s.findtext('name') or '').strip() == system and s.find('emulators') is not None:
                found = s
    emus, d_emu, d_core = [], '', ''
    if found is not None:
        for e in found.find('emulators').findall('emulator'):
            name = e.get('name') or ''
            cores = []
            for c in e.iter('core'):
                cn = (c.text or '').strip()
                if not cn:
                    continue
                cores.append(cn)
                if c.get('default') == 'true' and not d_emu:
                    d_emu, d_core = name, cn
            emus.append({'name': name, 'cores': cores})
    if not d_emu and emus:
        d_emu = emus[0]['name']
        d_core = emus[0]['cores'][0] if emus[0]['cores'] else ''
    return emus, d_emu, d_core

def list_dirs(paths):
    r = set()
    for p in paths:
        try:
            for n in os.listdir(p):
                if os.path.isdir(os.path.join(p, n)) and not n.startswith('.'):
                    r.add(n)
        except Exception:
            pass
    return sorted(r, key=str.lower)

def do_read(system, rom, lang):
    _ = translator(lang)
    cm = conf_map(conf_lines())
    g = gkey(system, rom)
    emus, d_emu, d_core = systems_def(system)
    cur_emu = cm.get(g + '.emulator', '')
    cur_core = cm.get(g + '.core', '')
    eff_emu = cur_emu or cm.get(system + '.emulator', '') or d_emu
    eff_core = cur_core or cm.get(system + '.core', '') or (d_core if eff_emu == d_emu else '')
    if not eff_core:
        for e in emus:
            if e['name'] == eff_emu and e['cores']:
                eff_core = e['cores'][0]
    try:
        root = ET.parse(ESD + '/es_features.cfg').getroot()
    except Exception as e:
        out({'error': 'es_features.cfg: %s' % e})
        return
    shared = {}
    sf = root.find('sharedFeatures')
    if sf is not None:
        for f in sf.findall('feature'):
            shared[f.get('value')] = f
    feats, seen = [], set()

    def collect(node, group_default=''):
        if node is None:
            return
        for ch in list(node):
            f = None
            if ch.tag == 'sharedFeature':
                f = shared.get(ch.get('value'))
            elif ch.tag == 'feature':
                f = ch
            if f is None:
                continue
            k = f.get('value')
            if not k or k in seen:
                continue
            seen.add(k)
            feats.append(f)

    def collect_systems(node):
        if node is None:
            return
        ss = node.find('systems')
        if ss is None:
            return
        for s in ss.findall('system'):
            if s.get('name') == system:
                collect(s)

    collect(root.find('globalFeatures'))
    for e in root.findall('emulator'):
        if e.get('name') != eff_emu:
            continue
        collect(e)
        collect_systems(e)
        cores = e.find('cores')
        if cores is not None:
            for c in cores.findall('core'):
                if c.get('name') == eff_core:
                    collect(c)
                    collect_systems(c)

    shaders = bezels = None
    opts = []
    for f in feats:
        if f.get('requires'):
            continue
        k = f.get('value')
        preset = f.get('preset') or ''
        choices = [[_(c.get('name') or ''), c.get('value') or ''] for c in f.findall('choice')]
        if not choices:
            if preset in ('switch', 'switchauto', 'switchon', 'switchoff'):
                choices = [[_('On'), '1'], [_('Off'), '0']]
            elif preset == 'sliderauto':
                try:
                    p = (f.get('preset-parameters') or '').split()
                    lo, hi, st = float(p[0]), float(p[1]), float(p[2])
                    unit = p[3] if len(p) > 3 else ''
                    v = lo
                    while v <= hi + 1e-9 and len(choices) < 200:
                        s = ('%g' % v)
                        choices.append([s + unit, s])
                        v += st
                except Exception:
                    choices = []
            elif preset == 'shaderset':
                if shaders is None:
                    shaders = list_dirs(['/usr/share/batocera/shaders/configs', '/userdata/shaders/configs'])
                choices = [[_('NONE'), 'none']] + [[s, s] for s in shaders]
            elif preset == 'bezel':
                if bezels is None:
                    bezels = list_dirs(['/usr/share/batocera/datainit/decorations', '/userdata/decorations'])
                choices = [[_('NONE'), 'none']] + [[b, b] for b in bezels]
        if not choices:
            continue
        group = f.get('submenu') or f.get('group') or ''
        opts.append({
            'key': k,
            'label': _(f.get('name') or k),
            'desc': _(f.get('description') or '') if f.get('description') else '',
            'group': _(group) if group else '',
            'choices': choices,
            'value': cm.get(g + '.' + k, ''),
            'inherited': cm.get(system + '.' + k, '') or cm.get('global.' + k, ''),
        })
    out({
        'gameKey': g, 'emulators': emus,
        'defaultEmulator': d_emu, 'defaultCore': d_core,
        'emulator': cur_emu, 'core': cur_core,
        'sysEmulator': cm.get(system + '.emulator', ''), 'sysCore': cm.get(system + '.core', ''),
        'effEmulator': eff_emu, 'effCore': eff_core,
        'options': opts,
    })

def out(d):
    # JSON en ASCII pur : aucune dependance a la locale du shell SSH
    sys.stdout.write(json.dumps(d) + '\n')
    sys.stdout.flush()

if __name__ == '__main__':
    # arguments rendus en UTF-8 meme si la locale du shell est ASCII
    args = [os.fsencode(a).decode('utf-8', 'replace') for a in sys.argv[1:]]
    try:
        mode = args[0]
        if mode == 'read':
            do_read(args[1], args[2], args[3] if len(args) > 3 else '')
        elif mode == 'set':
            a = args[3:]
            do_set(args[1], args[2], [(a[i], a[i + 1]) for i in range(0, len(a) - 1, 2)])
    except Exception as e:
        import traceback
        tb = traceback.extract_tb(e.__traceback__)
        where = ('%s:%s' % (tb[-1].name, tb[-1].lineno)) if tb else ''
        out({'error': '%s: %s (%s)' % (type(e).__name__, e, where)})
''';

String _shQ(String s) => "'${s.replaceAll("'", "'\\''")}'";

// Le script part par l'entrée standard, pas dans la ligne de commande :
// une commande SSH trop longue (> ~9 Ko) fait couper la connexion par le
// serveur SSH de Batocera.
String _py(List<String> args) =>
    'f=/tmp/.foclabroc_gameopts_\$\$.py; cat > "\$f" && '
    'python3 "\$f" ${args.map(_shQ).join(' ')} 2>&1; rm -f "\$f"';

/// Remplaçable dans les tests (aucune connexion SSH).
@visibleForTesting
Future<String> Function(String cmd)? gameOptionsRunOverride;

Future<String> _run(SshService ssh, String cmd) async {
  if (gameOptionsRunOverride != null) return gameOptionsRunOverride!(cmd);
  final client = ssh.client;
  if (client == null || !ssh.isConnected) throw Exception('Non connecté');
  final session = await client.execute(cmd);
  final reading = session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
  session.stdin.add(Uint8List.fromList(utf8.encode(_script)));
  await session.stdin.close();
  final bytes = await reading.timeout(const Duration(seconds: 30));
  await session.done.timeout(const Duration(seconds: 5), onTimeout: () {});
  return utf8.decode(bytes, allowMalformed: true).trim();
}

const _acronyms = {'AI', 'HUD', 'CRT', 'VRR', 'GPU', 'CPU', 'FPS', 'TDP', 'NTSC', 'PAL', 'BIOS', 'RAM', 'MSAA', 'FXAA',
  'SSAA', 'API', 'OSD', 'LCD', 'USB', 'IA', 'RA', '3D', '2D', 'HD', 'SD', 'UI', 'VR', 'NES', 'SNES'};

/// « GAME ASPECT RATIO » → « Game aspect ratio » (texte d'ES tout en majuscules).
String _nice(String s) {
  if (s.isEmpty || s != s.toUpperCase() || s == s.toLowerCase()) return s;
  final words = s.split(' ');
  final out = <String>[];
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    final bare = w.replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (_acronyms.contains(bare)) {
      out.add(w);
    } else {
      final l = w.toLowerCase();
      out.add(i == 0 && l.isNotEmpty ? l[0].toUpperCase() + l.substring(1) : l);
    }
  }
  return out.join(' ');
}

/// Ouvre les options avancées d'un jeu.
Future<void> showGameOptions(BuildContext context,
    {required SshService ssh, required String system, required String romPath, required String name}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (_) => _GameOptionsSheet(ssh: ssh, system: system, romPath: romPath, name: name),
  );
}

class _GameOptionsSheet extends StatefulWidget {
  final SshService ssh;
  final String system;
  final String romPath;
  final String name;
  const _GameOptionsSheet({required this.ssh, required this.system, required this.romPath, required this.name});

  @override
  State<_GameOptionsSheet> createState() => _GameOptionsSheetState();
}

class _GameOptionsSheetState extends State<_GameOptionsSheet> {
  Map<String, dynamic>? _data;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _errorDetail;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final out = await _run(widget.ssh, _py(['read', widget.system, widget.romPath, _lang]));
      final i = out.indexOf('{');
      Map<String, dynamic> data;
      try {
        data = jsonDecode(i >= 0 ? out.substring(i) : out) as Map<String, dynamic>;
      } catch (_) {
        throw Exception(out.isEmpty ? 'python3: no output' : out.split('\n').where((l) => l.trim().isNotEmpty).last);
      }
      if (data['error'] != null) throw Exception(data['error']);
      if (!mounted) return;
      setState(() { _data = data; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      var detail = e.toString().replaceFirst('Exception: ', '');
      if (detail.length > 300) detail = '${detail.substring(0, 300)}…';
      setState(() { _loading = false; _error = 'Impossible de lire les options de ce jeu.'; _errorDetail = detail; });
    }
  }

  Future<bool> _set(List<String> pairs) async {
    setState(() => _saving = true);
    try {
      final out = await _run(widget.ssh, _py(['set', widget.system, widget.romPath, ...pairs]));
      if (!out.contains('"ok": true')) throw Exception(out);
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Échec de l\'enregistrement dans batocera.conf'), backgroundColor: AppColors.danger));
      }
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<Map<String, dynamic>> get _options =>
      ((_data?['options'] as List?) ?? const []).cast<Map<String, dynamic>>();

  String _choiceLabel(Map<String, dynamic> o, String v) {
    for (final c in (o['choices'] as List)) {
      if ((c as List)[1].toString() == v) return _nice(c[0].toString());
    }
    return v;
  }

  String _emuLabel(String emu, String core) => core.isEmpty || core == emu ? emu : '$emu / $core';

  // ── Choix d'une valeur ──
  Future<String?> _pick({
    required String title,
    String? desc,
    required String autoLabel,
    required List<(String, String)> choices,
    required String current,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: choices.length > 8 ? 0.7 : 0.5,
        minChildSize: 0.3,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => Column(children: [
          const SizedBox(height: 8),
          Container(
            width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
              if (desc != null && desc.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(desc, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.35)),
              ],
            ]),
          ),
          Expanded(
            child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(8, 4, 8, 16), children: [
              for (final (label, value) in [(autoLabel, ''), ...choices])
                ListTile(
                  dense: true,
                  onTap: () => Navigator.of(ctx).pop(value),
                  title: Text(label,
                      style: TextStyle(
                          color: value == current ? AppColors.accent : AppColors.text,
                          fontWeight: value == current ? FontWeight.w700 : FontWeight.w500,
                          fontSize: 14)),
                  trailing: value == current ? Icon(Icons.check_rounded, color: AppColors.accent) : null,
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  Future<void> _editEmulator() async {
    final d = _data!;
    final choices = <(String, String)>[];
    for (final e in ((d['emulators'] as List?) ?? const []).cast<Map<String, dynamic>>()) {
      final emu = e['name'].toString();
      final cores = (e['cores'] as List).map((c) => c.toString()).toList();
      if (cores.isEmpty) {
        choices.add((emu, '$emu|'));
      } else {
        for (final c in cores) {
          choices.add((_emuLabel(emu, c), '$emu|$c'));
        }
      }
    }
    final sysEmu = (d['sysEmulator'] ?? '').toString();
    final autoEmu = sysEmu.isNotEmpty ? sysEmu : d['defaultEmulator'].toString();
    final autoCore = sysEmu.isNotEmpty ? (d['sysCore'] ?? '').toString() : d['defaultCore'].toString();
    final cur = (d['emulator'] ?? '').toString().isEmpty ? '' : '${d['emulator']}|${d['core'] ?? ''}';
    final v = await _pick(
      title: 'Émulateur',
      desc: 'Émulateur et cœur utilisés pour ce jeu. Les options proposées dépendent de ce choix.',
      autoLabel: 'Auto (${_emuLabel(autoEmu, autoCore)})',
      choices: choices,
      current: cur,
    );
    if (v == null || v == cur) return;
    final parts = v.split('|');
    final ok = await _set(['emulator', v.isEmpty ? '' : parts[0], 'core', v.isEmpty ? '' : parts[1]]);
    if (ok) _load(); // les options dépendent de l'émulateur
  }

  Future<void> _editOption(Map<String, dynamic> o) async {
    final cur = (o['value'] ?? '').toString();
    final inh = (o['inherited'] ?? '').toString();
    final v = await _pick(
      title: _nice(o['label'].toString()),
      desc: o['desc']?.toString(),
      autoLabel: inh.isEmpty ? 'Auto' : 'Auto (${_choiceLabel(o, inh)})',
      choices: [for (final c in (o['choices'] as List)) (_nice((c as List)[0].toString()), c[1].toString())],
      current: cur,
    );
    if (v == null || v == cur) return;
    if (await _set([o['key'].toString(), v]) && mounted) setState(() => o['value'] = v);
  }

  Future<void> _resetAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tout remettre en Auto ?'),
        content: const Text('Les réglages propres à ce jeu seront retirés de batocera.conf : il reprendra les réglages du système.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remettre en Auto')),
        ],
      ),
    );
    if (ok != true) return;
    final pairs = <String>['emulator', '', 'core', ''];
    for (final o in _options) {
      if ((o['value'] ?? '').toString().isNotEmpty) pairs.addAll([o['key'].toString(), '']);
    }
    if (await _set(pairs)) _load();
  }

  int get _customCount =>
      _options.where((o) => (o['value'] ?? '').toString().isNotEmpty).length +
      ((_data?['emulator'] ?? '').toString().isNotEmpty ? 1 : 0);

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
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
            Icon(Icons.tune_rounded, color: AppColors.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Options avancées',
                    style: TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
                Text(widget.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
              ]),
            ),
            IconButton(
              onPressed: _loading || _saving ? null : _load,
              icon: const Icon(Icons.refresh_rounded, size: 20, color: AppColors.textMuted),
            ),
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.textMuted),
            ),
          ]),
        ),
        if (_saving) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
        Expanded(child: _body(scroll)),
      ]),
    );
  }

  Widget _body(ScrollController scroll) {
    if (_loading && _data == null) {
      return ListView(controller: scroll, padding: const EdgeInsets.all(16), children: [
        for (var i = 0; i < 6; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Shimmer(
              child: Container(
                height: 58,
                decoration: BoxDecoration(color: AppColors.surfaceHigh, borderRadius: BorderRadius.circular(14)),
              ),
            ),
          ),
      ]);
    }
    if (_error != null) {
      return ListView(controller: scroll, padding: const EdgeInsets.all(24), children: [
        const Icon(Icons.error_outline_rounded, color: AppColors.warning, size: 40),
        const SizedBox(height: 10),
        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textSecondary)),
        if (_errorDetail != null && _errorDetail!.isNotEmpty) ...[
          const SizedBox(height: 8),
          SelectableText(_errorDetail!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5, fontFamily: 'monospace')),
        ],
        const SizedBox(height: 14),
        Center(child: TextButton(onPressed: _load, child: const Text('Réessayer'))),
      ]);
    }
    final d = _data!;
    final gameEmu = (d['emulator'] ?? '').toString();
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final o in _options) {
      groups.putIfAbsent((o['group'] ?? '').toString(), () => []).add(o);
    }
    return ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(14, 6, 14, 24), children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(4, 4, 4, 0),
        child: Row(children: [
          Icon(Icons.info_outline_rounded, size: 15, color: AppColors.textMuted),
          SizedBox(width: 6),
          Expanded(
            child: Text('Réglages pour ce jeu uniquement, comme dans « Options avancées du jeu » de Batocera. Pris en compte au prochain lancement.',
                style: TextStyle(color: AppColors.textMuted, fontSize: 11.5, height: 1.3)),
          ),
        ]),
      ),
      const SectionLabel('Émulateur', icon: Icons.memory_rounded),
      GroupCard(children: [
        RowTile(
          icon: Icons.memory_rounded,
          color: gameEmu.isEmpty ? AppColors.textMuted : AppColors.accent,
          iconSize: 36,
          dense: true,
          title: gameEmu.isEmpty
              ? 'Auto (${_emuLabel(d['effEmulator'].toString(), d['effCore'].toString())})'
              : _emuLabel(gameEmu, (d['core'] ?? '').toString()),
          subtitle: 'Touchez pour changer l\'émulateur ou le cœur',
          onTap: _saving ? null : _editEmulator,
        ),
      ]),
      if (_options.isEmpty)
        const Padding(
          padding: EdgeInsets.all(20),
          child: Text('Aucune option avancée pour cet émulateur.',
              textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
        ),
      for (final g in groups.entries) ...[
        SectionLabel(g.key.isEmpty ? 'Général' : _nice(g.key), icon: Icons.tune_rounded),
        GroupCard(children: [
          for (final o in g.value) _optionTile(o),
        ]),
      ],
      if (_customCount > 0) ...[
        const SizedBox(height: 18),
        OutlinedButton.icon(
          onPressed: _saving ? null : _resetAll,
          icon: const Icon(Icons.restart_alt_rounded, size: 18, color: AppColors.warning),
          label: Text('Tout remettre en Auto ($_customCount)', style: const TextStyle(color: AppColors.warning)),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: AppColors.warning),
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],
    ]);
  }

  Widget _optionTile(Map<String, dynamic> o) {
    final v = (o['value'] ?? '').toString();
    final inh = (o['inherited'] ?? '').toString();
    final set = v.isNotEmpty;
    return RowTile(
      icon: set ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
      color: set ? AppColors.accent : AppColors.textMuted,
      iconSize: 36,
      dense: true,
      title: _nice(o['label'].toString()),
      subtitle: set ? _choiceLabel(o, v) : (inh.isEmpty ? 'Auto' : 'Auto (${_choiceLabel(o, inh)})'),
      onTap: _saving ? null : () => _editOption(o),
    );
  }
}
