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
    # empty rom = options of the whole system (system.key)
    if not rom:
        return system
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

def _po_unq(x):
    x = x.strip()
    if len(x) >= 2 and x[0] == '"' and x[-1] == '"':
        x = x[1:-1]
    return x.replace('\\n', '\n').replace('\\"', '"').replace('\\t', '\t').replace('\\\\', '\\')

def _load_po(path, d):
    cur = {}
    key = None
    def flush():
        if 'msgid' in cur and cur.get('msgstr'):
            d[(cur.get('msgctxt'), cur['msgid'])] = cur['msgstr']
    with open(path, encoding='utf-8', errors='replace') as fh:
        for line in fh:
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            for k in ('msgctxt', 'msgid_plural', 'msgid', 'msgstr[0]', 'msgstr'):
                if line.startswith(k + ' '):
                    if k in ('msgctxt',) or (k == 'msgid' and 'msgstr' in cur):
                        flush()
                        cur = {}
                    kk = 'msgstr' if k == 'msgstr[0]' else k
                    cur[kk] = _po_unq(line[len(k):])
                    key = kk
                    break
            else:
                if line.startswith('"') and key:
                    cur[key] = cur.get(key, '') + _po_unq(line)
                elif line.startswith('msgstr['):
                    key = None
    flush()

def translator(lang, cm):
    """EmulationStation translations (the .po files ES reads)."""
    if not lang or lang.startswith('en'):
        return lambda s, ctx=None: s
    want = [cm.get('system.language', ''), lang + '_' + lang.upper(), lang]
    base = ESD + '/resources/locale'
    found = {}
    for root, dirs, files in os.walk(base):
        for f in files:
            if f in ('es-features.po', 'emulationstation2.po'):
                rel = os.path.relpath(root, base).split(os.sep)
                for i, w in enumerate(want):
                    if w and w in rel:
                        found.setdefault(i, []).append(os.path.join(root, f))
                        break
    d = {}
    for i in sorted(found):
        for p in sorted(found[i]):
            try:
                _load_po(p, d)
            except Exception:
                pass
        if d:
            break
    def tr(s, ctx=None):
        if not s:
            return s
        return d.get((ctx, s)) or d.get((None, s)) or s
    return tr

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

ON_OFF = [('ON', '1'), ('OFF', '0')]
RATIOS = ['4/3', '16/9', '16/10', '16/15', '21/9', '1/1', '2/1', '3/2', '3/4', '4/1', '9/16', '5/4', '6/5',
          '7/9', '8/3', '8/7', '19/12', '19/14', '30/17', '32/9']

# Standard ES options (shown only when the emulator/core declares them)
def standard_options(flags, custom_vals, shaders, bezels):
    o = []
    def add(flag, key, label, choices, desc='', group=''):
        if flag in flags and key not in custom_vals:
            o.append({'key': key, 'label': label, 'desc': desc, 'group': group, 'choices': choices, 'std': True})
    add('ratio', 'ratio', 'GAME ASPECT RATIO',
        [(r, r) for r in RATIOS] + [('Config', 'config'), ('Square pixel', 'squarepixel'),
                                    ('Core provided', 'core'), ('Custom', 'custom'), ('Full', 'full')],
        'Force the game to render in this aspect ratio.')
    add('smooth', 'smooth', 'SMOOTH GAMES (BILINEAR FILTERING)', ON_OFF)
    add('rewind', 'rewind', 'REWIND', ON_OFF)
    add('autosave', 'autosave', 'AUTO SAVE/LOAD ON GAME LAUNCH', ON_OFF,
        'Load latest savestate on game launch and save state when exiting game.')
    if shaders:
        add('shaders', 'shaderset', 'SHADER SET', [('NONE', 'none')] + [(x.upper(), x) for x in shaders])
    add('pixel_perfect', 'integerscale', 'INTEGER SCALING (PIXEL PERFECT)', ON_OFF)
    if bezels:
        g = 'DECORATIONS'
        add('decoration', 'bezel', 'DECORATION SET', [('NONE', 'none')] + [(x, x) for x in bezels], '', g)
        add('decoration', 'bezel_stretch', 'STRETCH BEZELS (4K & ULTRAWIDE)', ON_OFF, '', g)
        add('decoration', 'bezel.tattoo', 'SHOW CONTROLLER OVERLAYS',
            [('NO', '0'), ('SYSTEM CONTROLLERS', 'system'), ('CUSTOM .PNG IMAGE', 'custom')], '', g)
        add('decoration', 'bezel.tattoo_corner', 'OVERLAY CORNER',
            [('NORTH WEST', 'NW'), ('NORTH EAST', 'NE'), ('SOUTH EAST', 'SE'), ('SOUTH WEST', 'SW')], '', g)
    g = 'LATENCY REDUCTION'
    add('latency_reduction', 'runahead', 'RUN-AHEAD FRAMES', [('NONE', '0')] + [(str(i), str(i)) for i in range(1, 7)],
        'High numbers can result in visible jitter.', g)
    add('latency_reduction', 'secondinstance', 'USE SECOND INSTANCE FOR RUN-AHEAD', ON_OFF,
        'Can prevent audio skips on button presses.', g)
    add('latency_reduction', 'video_frame_delay_auto', 'AUTOMATIC FRAME DELAY', ON_OFF,
        'Automatically decrease frame delay temporarily to prevent frame drops. Can introduce stuttering.', g)
    add('latency_reduction', 'vrr_runloop_enable', 'VARIABLE REFRESH RATE (G-SYNC, FREESYNC)', ON_OFF,
        "Don't deviate from core requested timing. G-Sync, FreeSync, HDMI 2.1 VRR.", g)
    add('fullboot', 'fullboot', 'FULL BOOT', ON_OFF)
    add('emulated_wiimotes', 'emulatedwiimotes', 'EMULATED WIIMOTES', ON_OFF)
    add('screen_layout', 'layout_option', 'CHANGE SCREEN LAYOUT', [('LARGE SCREEN', '2'), ('SIDE BY SIDE', '3')])
    add('internal_resolution', 'internalresolution', 'INTERNAL RESOLUTION',
        [('1:1', '0')] + [('x%d' % i, str(i)) for i in (1, 2, 3, 4, 5, 8, 10)])
    add('autocontrollers', 'disableautocontrollers', 'AUTOCONFIGURE CONTROLLERS', [('ON', '0'), ('OFF', '1')])
    return o

STD_FLAGS = {'ratio', 'rewind', 'smooth', 'shaders', 'videofilters', 'pixel_perfect', 'decoration',
             'latency_reduction', 'game_translation', 'fullboot', 'emulated_wiimotes', 'screen_layout',
             'internal_resolution', 'videomode', 'colorization', 'autocontrollers'}

def has_battery():
    for t in glob.glob('/sys/class/power_supply/*/type'):
        try:
            if open(t).read().strip() == 'Battery':
                return True
        except Exception:
            pass
    return False

def do_read(system, rom, lang):
    cm = conf_map(conf_lines())
    _ = translator(lang, cm)
    g = gkey(system, rom)
    emus, d_emu, d_core = systems_def(system)
    def cv(k):
        v = cm.get(k, '')
        return '' if v == 'auto' else v
    cur_emu = cv(g + '.emulator')
    cur_core = cv(g + '.core')
    sys_scope = not rom
    eff_emu = cur_emu or ('' if sys_scope else cv(system + '.emulator')) or d_emu
    eff_core = cur_core or ('' if sys_scope else cv(system + '.core')) or (d_core if eff_emu == d_emu else '')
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

    flags = set()
    custom = []

    def names(attr):
        return [x.strip() for x in (attr or '').split(',') if x.strip()]

    # same logic as ES CustomFeatures::loadCustomFeatures / parseFeatures
    def load(node):
        for n in names(node.get('features')):
            if n in shared:
                custom.append((shared[n], None))
            elif n in STD_FLAGS or n == 'autosave':
                flags.add(n)
        cont = node.find('features')
        if cont is None:
            cont = node
        for ch in list(cont):
            if ch.tag == 'sharedFeature':
                f = None
                if ch.get('name'):
                    f = next((x for x in shared.values() if x.get('name') == ch.get('name')), None)
                if f is None:
                    f = shared.get(ch.get('value'))
                if f is not None:
                    custom.append((f, ch))
            elif ch.tag == 'feature' and ch.get('name'):
                custom.append((ch, None))

    def load_systems(node):
        ss = node.find('systems')
        if ss is None:
            ss = node
        for s in ss.findall('system'):
            if system in names(s.get('name')):
                load(s)

    for e in root.findall('emulator'):
        if eff_emu not in names(e.get('name')):
            continue
        load(e)
        load_systems(e)
        cores = e.find('cores')
        if cores is None:
            cores = e
        for c in cores.findall('core'):
            if eff_core in names(c.get('name')):
                load(c)
                load_systems(c)

    shaders = bezels = None
    def shader_list():
        return list_dirs(['/usr/share/batocera/shaders/configs', '/userdata/shaders/configs'])
    def bezel_list():
        return list_dirs(['/usr/share/batocera/datainit/decorations', '/userdata/decorations'])

    bat = None
    opts, seen = [], set()
    items = []
    for f, ref in custom:
        def at(k):
            if ref is not None and ref.get(k) is not None:
                return ref.get(k)
            return f.get(k)
        k = f.get('value') or (f.get('name') or '').replace(' ', '_')
        if not k or k in seen:
            continue
        preset = at('preset') or ''
        if preset == 'hidden':
            continue
        req = at('requires') or ''
        if req == 'battery':
            if bat is None:
                bat = has_battery()
            if not bat:
                continue
        elif req and not cm.get(req, ''):
            continue
        seen.add(k)
        choices = []
        for c in f.findall('choice'):
            if not c.get('name'):
                continue
            choices.append((c.get('name'), c.get('value') if c.get('value') is not None else c.get('name').replace(' ', '_')))
        if req and req != 'battery':
            sup = cm.get(req, '').split()
            choices = [c for c in choices if c[1] in sup]
        if not choices:
            if preset.startswith('switch'):
                choices = [('ON', '1'), ('OFF', '0')]
            elif preset == 'sliderauto':
                try:
                    p = (at('preset-parameters') or '').split()
                    lo, hi, st = float(p[0]), float(p[1]), float(p[2])
                    unit = p[3] if len(p) > 3 else ''
                    v = lo
                    while v <= hi + 1e-9 and len(choices) < 200:
                        s = '%g' % v
                        choices.append((s + unit, s))
                        v += st
                except Exception:
                    choices = []
            elif preset == 'shaderset':
                shaders = shader_list() if shaders is None else shaders
                choices = [('NONE', 'none')] + [(x, x) for x in shaders]
            elif preset == 'bezel':
                bezels = bezel_list() if bezels is None else bezels
                choices = [('NONE', 'none')] + [(x, x) for x in bezels]
        if not choices:
            continue
        try:
            order = int(at('order') or 0)
        except Exception:
            order = 0
        items.append((order, len(items), {
            'key': k, 'label': f.get('name') or k, 'desc': f.get('description') or '',
            'group': at('submenu') or at('group') or '', 'choices': choices, 'std': False}))
    items.sort(key=lambda x: (x[0], x[1]))

    std = standard_options(flags, seen,
                           shader_list() if 'shaders' in flags else None,
                           bezel_list() if 'decoration' in flags else None)
    for o in std + [x[2] for x in items]:
        ctx = None if o['std'] else 'game_options'
        opts.append({
            'key': o['key'],
            'label': _(o['label'], ctx),
            'desc': _(o['desc'], ctx) if o['desc'] else '',
            'group': _(o['group'], ctx) if o['group'] else '',
            'choices': [[_(c[0], ctx), c[1]] for c in o['choices']],
            'value': cv(g + '.' + o['key']),
            'inherited': (cv('global.' + o['key']) if sys_scope
                          else (cv(system + '.' + o['key']) or cv('global.' + o['key']))),
        })
    out({
        'gameKey': g, 'scope': 'system' if sys_scope else 'game', 'emulators': emus,
        'defaultEmulator': d_emu, 'defaultCore': d_core,
        'emulator': cur_emu, 'core': cur_core,
        'sysEmulator': cm.get(system + '.emulator', ''), 'sysCore': cm.get(system + '.core', ''),
        'effEmulator': eff_emu, 'effCore': eff_core,
        'options': opts,
    })

def out(d):
    # pure ASCII JSON: no dependency on the SSH shell locale
    sys.stdout.write(json.dumps(d) + '\n')
    sys.stdout.flush()

if __name__ == '__main__':
    # arguments decoded as UTF-8 even if the shell locale is ASCII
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
String _py(List<String> args) => 'f=/tmp/.foclabroc_gameopts_\$\$.py; cat > "\$f" && '
    'python3 "\$f" ${args.map(_shQ).join(' ')} 2>&1; rm -f "\$f"';

/// Remplaçable dans les tests (aucune connexion SSH).
@visibleForTesting
Future<String> Function(String cmd)? gameOptionsRunOverride;

// Commande simple, sans script envoyé sur l'entrée standard
Future<String> _runCmd(SshService ssh, String cmd) async {
  if (gameOptionsRunOverride != null) return gameOptionsRunOverride!(cmd);
  final client = ssh.client;
  if (client == null || !ssh.isConnected) throw Exception('Non connecté');
  final session = await client.execute(cmd);
  final bytes = await session.stdout
      .fold<List<int>>([], (a, b) => a..addAll(b))
      .timeout(const Duration(seconds: 15));
  return utf8.decode(bytes, allowMalformed: true).trim();
}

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

const _acronyms = {
  'AI',
  'HUD',
  'CRT',
  'VRR',
  'GPU',
  'CPU',
  'FPS',
  'TDP',
  'NTSC',
  'PAL',
  'BIOS',
  'RAM',
  'MSAA',
  'FXAA',
  'SSAA',
  'API',
  'OSD',
  'LCD',
  'USB',
  'IA',
  'RA',
  '3D',
  '2D',
  'HD',
  'SD',
  'UI',
  'VR',
  'NES',
  'SNES'
};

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
  bool get _sys => widget.romPath.isEmpty; // options du système entier
  bool _changed = false; // modifié depuis l'ouverture → ES doit redémarrer pour l'afficher
  final _open = <String>{}; // catégories dépliées
  String? _error;
  String? _errorDetail;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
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
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      var detail = e.toString().replaceFirst('Exception: ', '');
      if (detail.length > 300) detail = '${detail.substring(0, 300)}…';
      setState(() {
        _loading = false;
        _error = 'Impossible de lire les options de ce jeu.';
        _errorDetail = detail;
      });
    }
  }

  Future<bool> _set(List<String> pairs) async {
    setState(() => _saving = true);
    try {
      final out = await _run(widget.ssh, _py(['set', widget.system, widget.romPath, ...pairs]));
      if (!out.contains('"ok": true')) throw Exception(out);
      if (mounted && !_changed) setState(() => _changed = true);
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

  List<Map<String, dynamic>> get _options => ((_data?['options'] as List?) ?? const []).cast<Map<String, dynamic>>();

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
            width: 40,
            height: 4,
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
            child: ListView(
                controller: scroll,
                padding: EdgeInsets.fromLTRB(8, 4, 8, 16 + MediaQuery.of(ctx).viewPadding.bottom),
                children: [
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
    final sysEmu = _sys ? '' : (d['sysEmulator'] ?? '').toString();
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

  // ES ne relit batocera.conf qu'au démarrage (SystemConf chargé une seule fois)
  Future<void> _restartEs() async {
    try {
      final running = await _runCmd(widget.ssh, 'curl -s http://127.0.0.1:1234/runningGame');
      if (running.isNotEmpty && !running.contains('"msg"')) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Un jeu est en cours : quitte-le avant de redémarrer EmulationStation.')));
        }
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Redémarrer EmulationStation ?'),
        content: const Text('L\'écran de la Batocera revient au démarrage d\'ES (quelques secondes). Rien n\'est perdu.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Redémarrer')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _runCmd(widget.ssh, '(batocera-es-swissknife --restart >/dev/null 2>&1 &)');
      if (mounted) {
        setState(() => _changed = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('EmulationStation redémarre…')));
      }
    } catch (_) {}
  }

  Future<void> _resetAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Tout remettre en Auto ?'),
        content: Text(_sys
            ? 'Les réglages de ce système seront retirés de batocera.conf : il reprendra les réglages globaux de Batocera. Les réglages propres à un jeu sont conservés.'
            : 'Les réglages propres à ce jeu seront retirés de batocera.conf : il reprendra les réglages du système.'),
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
          width: 40,
          height: 4,
          decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 4, 0),
          child: Row(children: [
            Icon(Icons.tune_rounded, color: AppColors.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_sys ? 'Options avancées du système' : 'Options avancées',
                    style: const TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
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
    // marge basse = barre de navigation Android (boutons / geste)
    final bottom = MediaQuery.of(context).viewPadding.bottom;
    return ListView(controller: scroll, padding: EdgeInsets.fromLTRB(14, 6, 14, 24 + bottom), children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
        child: Row(children: [
          const Icon(Icons.info_outline_rounded, size: 15, color: AppColors.textMuted),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
                _sys
                    ? 'Réglages pour tous les jeux de ce système, comme dans « Réglages avancés du système » de Batocera. Un réglage propre à un jeu reste prioritaire.'
                    : 'Réglages pour ce jeu uniquement, comme dans « Options avancées du jeu » de Batocera. Pris en compte au prochain lancement.',
                style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5, height: 1.3)),
          ),
        ]),
      ),
      if (_changed)
        Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          decoration: BoxDecoration(
            color: AppColors.warning.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
          ),
          child: Row(children: [
            const Icon(Icons.restart_alt_rounded, color: AppColors.warning, size: 20),
            const SizedBox(width: 10),
            const Expanded(
              child: Text('EmulationStation ne relit ses réglages qu\'au démarrage : ses menus afficheront ces changements après un redémarrage. Le jeu, lui, les utilise dès son prochain lancement.',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 12, height: 1.35)),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: _saving ? null : _restartEs,
              child: const Text('Redémarrer ES', style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.w700)),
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
      if (groups.isNotEmpty) const SizedBox(height: 14),
      for (final g in groups.entries)
        _groupSection(g.key.isEmpty ? 'Général' : _nice(g.key), g.value),
      // Toujours visible ; grisé tant qu'aucune option n'est modifiée
      const SizedBox(height: 8),
      Builder(builder: (context) {
        final n = _customCount;
        final c = n > 0 ? AppColors.warning : AppColors.textMuted;
        return OutlinedButton.icon(
          onPressed: _saving || n == 0 ? null : _resetAll,
          icon: Icon(Icons.restart_alt_rounded, size: 18, color: c),
          label: Text(n > 0 ? 'Tout remettre en Auto ($n)' : 'Tout remettre en Auto', style: TextStyle(color: c)),
          style: OutlinedButton.styleFrom(
            side: BorderSide(color: n > 0 ? AppColors.warning : AppColors.border),
            padding: const EdgeInsets.symmetric(vertical: 13),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        );
      }),
    ]);
  }

  // Catégorie dépliante : en-tête (nom, nombre d'options, nombre modifiées) + options
  Widget _groupSection(String title, List<Map<String, dynamic>> opts) {
    final open = _open.contains(title);
    final changed = opts.where((o) => (o['value'] ?? '').toString().isNotEmpty).length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: UiCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => open ? _open.remove(title) : _open.add(title)),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: (changed > 0 ? AppColors.accent : AppColors.textMuted).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.tune_rounded,
                      size: 18, color: changed > 0 ? AppColors.accent : AppColors.textSecondary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title,
                        style: const TextStyle(color: AppColors.text, fontSize: 14.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(
                      '${opts.length} option${opts.length > 1 ? 's' : ''}'
                      '${changed > 0 ? ' · $changed ${changed > 1 ? 'modifiées' : 'modifiée'}' : ''}',
                      style: TextStyle(
                          color: changed > 0 ? AppColors.accent : AppColors.textMuted,
                          fontSize: 12,
                          fontWeight: changed > 0 ? FontWeight.w600 : FontWeight.w400),
                    ),
                  ]),
                ),
                AnimatedRotation(
                  turns: open ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: const Icon(Icons.expand_more_rounded, color: AppColors.textMuted),
                ),
              ]),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: open
                ? Column(children: [
                    const Divider(height: 1, thickness: 1, color: AppColors.border),
                    Container(
                      width: double.infinity,
                      decoration: const BoxDecoration(
                        color: AppColors.bg,
                        borderRadius: BorderRadius.vertical(bottom: Radius.circular(17)),
                      ),
                      padding: const EdgeInsets.all(4),
                      child: Column(children: [
                        for (var i = 0; i < opts.length; i++) ...[
                          if (i > 0)
                            const Divider(height: 1, thickness: 1, color: AppColors.border, indent: 12, endIndent: 12),
                          _optionTile(opts[i]),
                        ],
                      ]),
                    ),
                  ])
                : const SizedBox(width: double.infinity),
          ),
        ]),
      ),
    );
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
