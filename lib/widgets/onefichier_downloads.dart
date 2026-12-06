import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/app_state.dart';
import '../services/ssh_service.dart';
import '../theme/app_theme.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Mes fichiers 1fichier : liste d'un dossier partagé de l'utilisateur et
// téléchargement direct par Batocera dans /userdata/roms/<système>/.
// Le lien du dossier et la clé API (compte Premium) restent sur le téléphone.
// ═══════════════════════════════════════════════════════════════════════════

const _kFolderPref = 'onefichier_folder_url';
const _kKeyPref = 'onefichier_api_key';
const _kLastSystemPref = 'onefichier_last_system';
const _statusFile = '/tmp/.foclabroc_1f.json';
const _jobFile = '/tmp/.foclabroc_1f_job.json';
const _scriptFile = '/tmp/.foclabroc_1f.py';

/// Commande SSH directe (sans bash -l), sortie UTF-8.
Future<String> _run(SshService ssh, String cmd) async {
  final client = ssh.client;
  if (client == null || !ssh.isConnected) throw Exception('Non connecté');
  final session = await client.execute(cmd);
  final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
  await session.done;
  return utf8.decode(bytes, allowMalformed: true).trim();
}

/// Identifiant du dossier à partir de son lien (https://1fichier.com/dir/XXXX).
String? _folderId(String url) {
  final m = RegExp(r'1fichier\.com/dir/([A-Za-z0-9]+)').firstMatch(url.trim());
  return m?.group(1);
}

String _fmtSize(num bytes) {
  if (bytes <= 0) return '';
  if (bytes >= 1073741824) return '${(bytes / 1073741824).toStringAsFixed(2)} Go';
  if (bytes >= 1048576) return '${(bytes / 1048576).toStringAsFixed(1)} Mo';
  return '${(bytes / 1024).toStringAsFixed(0)} Ko';
}

/// Système proposé d'après l'extension (seulement quand elle est sans ambiguïté).
const _extSystems = {
  'nes': 'nes', 'fds': 'fds', 'sfc': 'snes', 'smc': 'snes', 'gb': 'gb', 'gbc': 'gbc',
  'gba': 'gba', 'n64': 'n64', 'z64': 'n64', 'v64': 'n64', 'nds': 'nds', '3ds': '3ds',
  'md': 'megadrive', 'gen': 'megadrive', 'smd': 'megadrive', 'sms': 'mastersystem',
  'gg': 'gamegear', 'pce': 'pcengine', 'a26': 'atari2600', 'a78': 'atari7800',
  'lnx': 'lynx', 'ws': 'wswan', 'wsc': 'wswanc', 'ngp': 'ngp', 'ngc': 'ngpc',
  'vb': 'virtualboy', 'col': 'colecovision', 'int': 'intellivision', 'vec': 'vectrex',
  'nsp': 'switch', 'xci': 'switch', 'rvz': 'wii', 'wbfs': 'wii', 'pbp': 'psp',
};

/// Script lancé en arrière-plan sur Batocera : demande un lien direct à l'API
/// 1fichier pour chaque fichier puis le télécharge (le lien est lié à l'IP qui
/// le demande, d'où l'appel depuis Batocera). Progression dans un fichier JSON.
const _downloadScript = r"""
import os, sys, json, time, signal, urllib.request, urllib.error
J, P = sys.argv[1], sys.argv[2]
with open(J) as f:
    job = json.load(f)
os.remove(J)
key, dest, files = job['key'], job['dest'], job['files']
S = {'state': 'run', 'pid': os.getpid(), 'dest': dest, 'cur': 0, 'done': 0, 'total': 0,
     'items': [{'name': x['name'], 'st': 'wait'} for x in files]}
part = [None]
def save():
    S['t'] = time.time()
    tmp = P + '.tmp'
    with open(tmp, 'w') as f:
        f.write(json.dumps(S))
    os.replace(tmp, P)
def stop(*_):
    if part[0]:
        try:
            os.remove(part[0])
        except Exception:
            pass
    for it in S['items']:
        if it['st'] in ('wait', 'run'):
            it['st'] = 'cancel'
    S['state'] = 'cancel'
    save()
    sys.exit(0)
signal.signal(signal.SIGTERM, stop)
if not dest.startswith('/userdata/roms/') or '..' in dest or not os.path.isdir(dest):
    S['state'] = 'error'
    S['error'] = 'bad destination'
    save()
    sys.exit(1)
UA = {'User-Agent': 'foclabroc-remote'}
for i, x in enumerate(files):
    it = S['items'][i]
    S['cur'], S['done'], S['total'] = i, 0, int(x.get('size') or 0)
    name = os.path.basename(x['name'].replace('\\', '/')).strip()
    if not name or name in ('.', '..'):
        it['st'], it['error'] = 'error', 'bad name'
        continue
    path = os.path.join(dest, name)
    if os.path.exists(path) and (not S['total'] or os.path.getsize(path) == S['total']):
        it['st'] = 'skip'
        save()
        continue
    it['st'] = 'run'
    save()
    try:
        req = urllib.request.Request('https://api.1fichier.com/v1/download/get_token.cgi',
            data=json.dumps({'url': x['link']}).encode(),
            headers={'Authorization': 'Bearer ' + key, 'Content-Type': 'application/json'})
        with urllib.request.urlopen(req, timeout=30) as r:
            res = json.loads(r.read().decode() or '{}')
        if res.get('status') != 'OK' or not res.get('url'):
            raise Exception(res.get('message') or 'API KO')
        part[0] = path + '.part'
        with urllib.request.urlopen(urllib.request.Request(res['url'], headers=UA), timeout=60) as r, open(part[0], 'wb') as f:
            S['total'] = int(r.headers.get('Content-Length') or 0) or S['total']
            last = 0
            while True:
                b = r.read(512 * 1024)
                if not b:
                    break
                f.write(b)
                S['done'] += len(b)
                if time.time() - last > 0.7:
                    save()
                    last = time.time()
        os.replace(part[0], path)
        part[0] = None
        it['st'] = 'ok'
    except urllib.error.HTTPError as e:
        try:
            msg = json.loads(e.read().decode()).get('message') or str(e)
        except Exception:
            msg = str(e)
        it['st'], it['error'] = 'error', msg
    except Exception as e:
        it['st'], it['error'] = 'error', str(e)
    if part[0]:
        try:
            os.remove(part[0])
        except Exception:
            pass
        part[0] = None
    save()
    time.sleep(1)
S['state'] = 'done'
save()
try:
    urllib.request.urlopen('http://127.0.0.1:1234/reloadgames', timeout=20).read()
except Exception:
    pass
""";

class OneFichierScreen extends StatefulWidget {
  const OneFichierScreen({super.key});

  @override
  State<OneFichierScreen> createState() => _OneFichierScreenState();
}

class _OneFichierScreenState extends State<OneFichierScreen> {
  String _folderUrl = '';
  String _apiKey = '';
  List<Map<String, dynamic>> _files = [];
  final Set<String> _selected = {};
  bool _loading = false;
  String? _error;
  String _query = '';
  Map<String, dynamic>? _status;
  Timer? _timer;

  SshService get _ssh => context.read<AppState>().ssh;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    final p = await SharedPreferences.getInstance();
    _folderUrl = p.getString(_kFolderPref) ?? '';
    _apiKey = p.getString(_kKeyPref) ?? '';
    if (!mounted) return;
    setState(() {});
    if (_folderUrl.isNotEmpty) await _loadList();
    await _readStatus();
  }

  // ─── Liste du dossier ────────────────────────────────────────────────────
  Future<void> _loadList() async {
    final id = _folderId(_folderUrl);
    if (id == null) {
      setState(() => _error = 'Lien de dossier 1fichier invalide (https://1fichier.com/dir/…).');
      return;
    }
    setState(() { _loading = true; _error = null; });
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await http.getUrl(Uri.parse('https://1fichier.com/dir/$id?json=1'));
      req.headers.set('User-Agent', 'foclabroc-remote');
      final res = await req.close().timeout(const Duration(seconds: 30));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
      final data = jsonDecode(body);
      if (data is! List) throw Exception('Réponse inattendue de 1fichier');
      final files = <Map<String, dynamic>>[];
      for (final e in data) {
        if (e is Map && e['link'] != null && e['filename'] != null) {
          files.add({
            'name': e['filename'].toString(),
            'link': e['link'].toString(),
            'size': num.tryParse('${e['size'] ?? 0}') ?? 0,
          });
        }
      }
      files.sort((a, b) => a['name'].toString().toLowerCase().compareTo(b['name'].toString().toLowerCase()));
      if (!mounted) return;
      setState(() {
        _files = files;
        _selected.removeWhere((l) => !files.any((f) => f['link'] == l));
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Impossible de lire le dossier 1fichier.\n$e');
    } finally {
      http.close(force: true);
      if (mounted) setState(() => _loading = false);
    }
  }

  // ─── Suivi du téléchargement sur Batocera ────────────────────────────────
  Future<void> _readStatus() async {
    try {
      final raw = await _run(_ssh, 'cat $_statusFile 2>/dev/null');
      if (raw.isEmpty) return;
      final st = jsonDecode(raw) as Map<String, dynamic>;
      // Un état « run » dont le processus n'existe plus = interrompu (redémarrage…)
      if (st['state'] == 'run') {
        final alive = await _run(_ssh, 'kill -0 ${int.tryParse('${st['pid']}') ?? 0} 2>/dev/null && echo 1');
        if (alive != '1') st['state'] = 'cancel';
      }
      if (!mounted) return;
      setState(() => _status = st);
      _timer?.cancel();
      if (st['state'] == 'run') {
        _timer = Timer(const Duration(seconds: 1), _readStatus);
      }
    } catch (_) {
      _timer?.cancel();
      _timer = Timer(const Duration(seconds: 3), _readStatus);
    }
  }

  Future<void> _cancel() async {
    final pid = int.tryParse('${_status?['pid']}') ?? 0;
    if (pid <= 0) return;
    try {
      await _run(_ssh, 'kill $pid 2>/dev/null');
    } catch (_) {}
    await Future.delayed(const Duration(milliseconds: 600));
    await _readStatus();
  }

  Future<void> _clearStatus() async {
    try {
      await _run(_ssh, 'rm -f $_statusFile');
    } catch (_) {}
    if (mounted) setState(() => _status = null);
  }

  // ─── Lancement ───────────────────────────────────────────────────────────
  Future<void> _download() async {
    final messenger = ScaffoldMessenger.of(context);
    if (_apiKey.isEmpty) {
      messenger.showSnackBar(const SnackBar(content: Text('Renseigne ta clé API 1fichier (compte Premium) pour télécharger.')));
      await _openSettings();
      if (_apiKey.isEmpty) return;
    }
    final chosen = _files.where((f) => _selected.contains(f['link'])).toList();
    if (chosen.isEmpty) return;
    // Système proposé : celui de l'extension si tous les fichiers concordent
    final guesses = chosen.map((f) {
      final n = f['name'].toString().toLowerCase();
      final i = n.lastIndexOf('.');
      return i < 0 ? null : _extSystems[n.substring(i + 1)];
    }).toSet();
    final p = await SharedPreferences.getInstance();
    final suggested = guesses.length == 1 && guesses.first != null ? guesses.first! : (p.getString(_kLastSystemPref) ?? '');
    if (!mounted) return;
    final system = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (_) => _SystemPicker(ssh: _ssh, suggested: suggested),
    );
    if (system == null || system.isEmpty || system.contains('/') || system.startsWith('.')) return;
    await p.setString(_kLastSystemPref, system);
    final job = jsonEncode({
      'key': _apiKey,
      'dest': '/userdata/roms/$system',
      'files': chosen.map((f) => {'name': f['name'], 'link': f['link'], 'size': f['size']}).toList(),
    });
    try {
      // La clé passe par un fichier privé (pas en argument visible dans ps),
      // supprimé par le script dès sa lecture.
      await _run(_ssh,
          'umask 077; rm -f $_statusFile; '
          'echo ${base64.encode(utf8.encode(job))} | base64 -d > $_jobFile && '
          'echo ${base64.encode(utf8.encode(_downloadScript))} | base64 -d > $_scriptFile && '
          'setsid python3 $_scriptFile $_jobFile $_statusFile </dev/null >/dev/null 2>&1 &');
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('$e'), backgroundColor: AppColors.danger));
      return;
    }
    if (!mounted) return;
    setState(() {
      _selected.clear();
      _status = {'state': 'run', 'items': chosen.map((f) => {'name': f['name'], 'st': 'wait'}).toList(), 'dest': '/userdata/roms/$system'};
    });
    await Future.delayed(const Duration(milliseconds: 800));
    await _readStatus();
  }

  // ─── Réglages ────────────────────────────────────────────────────────────
  Future<void> _openSettings() async {
    final folderCtrl = TextEditingController(text: _folderUrl);
    final keyCtrl = TextEditingController(text: _apiKey);
    var hide = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          title: const Text('Réglages 1fichier'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: folderCtrl,
                decoration: const InputDecoration(labelText: 'Lien du dossier partagé', hintText: 'https://1fichier.com/dir/…'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: keyCtrl,
                obscureText: hide,
                decoration: InputDecoration(
                  labelText: 'Clé API (compte Premium)',
                  suffixIcon: IconButton(
                    icon: Icon(hide ? Icons.visibility_rounded : Icons.visibility_off_rounded),
                    onPressed: () => setD(() => hide = !hide),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              const Text('La clé se génère sur 1fichier.com → Paramètres → API (console/params.pl). Elle reste sur ce téléphone et sert uniquement à demander les liens de téléchargement.', style: TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
    final folder = folderCtrl.text.trim();
    final key = keyCtrl.text.trim();
    folderCtrl.dispose();
    keyCtrl.dispose();
    if (ok != true) return;
    final p = await SharedPreferences.getInstance();
    await p.setString(_kFolderPref, folder);
    await p.setString(_kKeyPref, key);
    final changed = folder != _folderUrl;
    if (!mounted) return;
    setState(() { _folderUrl = folder; _apiKey = key; });
    if (changed) {
      _files = [];
      _selected.clear();
      if (folder.isNotEmpty) await _loadList();
    }
  }

  // ─── Interface ───────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final q = _query.toLowerCase();
    final shown = q.isEmpty ? _files : _files.where((f) => f['name'].toString().toLowerCase().contains(q)).toList();
    final allShownSelected = shown.isNotEmpty && shown.every((f) => _selected.contains(f['link']));
    final running = _status?['state'] == 'run';
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mes fichiers 1fichier'),
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _loading || _folderUrl.isEmpty ? null : _loadList,
          ),
          IconButton(
            tooltip: 'Réglages 1fichier',
            icon: const Icon(Icons.settings_rounded),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          if (_status != null) _StatusPanel(status: _status!, onCancel: _cancel, onClose: _clearStatus),
          if (_folderUrl.isEmpty)
            Expanded(child: _empty(Icons.cloud_outlined, 'Aucun dossier configuré.\nAjoute le lien de ton dossier partagé 1fichier.', action: TextButton.icon(
              onPressed: _openSettings,
              icon: const Icon(Icons.settings_rounded),
              label: const Text('Configurer'),
            )))
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 4),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    onChanged: (v) => setState(() => _query = v),
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search_rounded),
                      hintText: 'Rechercher',
                    ),
                  ),
                ),
                IconButton(
                  tooltip: allShownSelected ? 'Tout désélectionner' : 'Tout sélectionner',
                  icon: Icon(allShownSelected ? Icons.deselect_rounded : Icons.select_all_rounded),
                  onPressed: shown.isEmpty ? null : () => setState(() {
                    for (final f in shown) {
                      allShownSelected ? _selected.remove(f['link']) : _selected.add(f['link']);
                    }
                  }),
                ),
              ]),
            ),
            Expanded(child: _listBody(shown)),
          ],
        ]),
      ),
      bottomNavigationBar: _selected.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
                child: ElevatedButton.icon(
                  onPressed: running ? null : _download,
                  icon: const Icon(Icons.download_rounded),
                  label: Text(running
                      ? 'Téléchargement en cours…'
                      : 'Télécharger (${_selected.length}) · ${_fmtSize(_files.where((f) => _selected.contains(f['link'])).fold<num>(0, (a, f) => a + (f['size'] as num)))}'),
                ),
              ),
            ),
    );
  }

  Widget _listBody(List<Map<String, dynamic>> shown) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return _empty(Icons.error_outline_rounded, _error!, action: TextButton.icon(
        onPressed: _loadList,
        icon: const Icon(Icons.refresh_rounded),
        label: const Text('Réessayer'),
      ));
    }
    if (shown.isEmpty) return _empty(Icons.folder_off_rounded, _files.isEmpty ? 'Dossier vide.' : 'Aucun fichier ne correspond.');
    return RefreshIndicator(
      onRefresh: _loadList,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        itemCount: shown.length,
        itemBuilder: (_, i) {
          final f = shown[i];
          final sel = _selected.contains(f['link']);
          return CheckboxListTile(
            value: sel,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            onChanged: (v) => setState(() => v == true ? _selected.add(f['link']) : _selected.remove(f['link'])),
            title: Text(f['name'], style: const TextStyle(fontSize: 13.5)),
            subtitle: Text(_fmtSize(f['size'] as num), style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
          );
        },
      ),
    );
  }

  Widget _empty(IconData icon, String text, {Widget? action}) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 48, color: AppColors.textMuted),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted)),
            if (action != null) ...[const SizedBox(height: 12), action],
          ]),
        ),
      );
}

/// Bandeau de progression de la file de téléchargement.
class _StatusPanel extends StatelessWidget {
  final Map<String, dynamic> status;
  final VoidCallback onCancel, onClose;
  const _StatusPanel({required this.status, required this.onCancel, required this.onClose});

  @override
  Widget build(BuildContext context) {
    final state = status['state'];
    final items = (status['items'] as List? ?? const []).cast<Map>();
    final cur = (status['cur'] as num?)?.toInt() ?? 0;
    final done = (status['done'] as num?)?.toDouble() ?? 0;
    final total = (status['total'] as num?)?.toDouble() ?? 0;
    final ok = items.where((e) => e['st'] == 'ok').length;
    final skip = items.where((e) => e['st'] == 'skip').length;
    final errors = items.where((e) => e['st'] == 'error').toList();
    final running = state == 'run';
    final curName = running && cur < items.length ? items[cur]['name'].toString() : '';
    final title = switch (state) {
      'run' => 'Téléchargement ${cur + 1}/${items.length}',
      'done' => 'Téléchargements terminés',
      'cancel' => 'Téléchargement interrompu',
      _ => 'Échec du téléchargement',
    };
    final color = running ? AppColors.accent : (state == 'done' && errors.isEmpty ? AppColors.success : AppColors.warning);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(running ? Icons.downloading_rounded : Icons.download_done_rounded, color: color, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700))),
            if (running)
              TextButton(onPressed: onCancel, child: const Text('Arrêter'))
            else
              IconButton(icon: const Icon(Icons.close_rounded, size: 20), onPressed: onClose),
          ]),
          if (running) ...[
            Text(curName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(value: total > 0 ? (done / total).clamp(0.0, 1.0) : null, minHeight: 7),
              ),
            ),
            const SizedBox(height: 4),
            Text('${_fmtSize(done)}${total > 0 ? ' / ${_fmtSize(total)}' : ''}',
                style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
          ] else ...[
            Text('$ok OK${skip > 0 ? ' · $skip déjà présents' : ''}${errors.isNotEmpty ? ' · ${errors.length} en erreur' : ''}'
                '${status['dest'] != null ? '\n→ ${status['dest']}' : ''}',
                style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
            for (final e in errors.take(4))
              Padding(
                padding: const EdgeInsets.only(top: 4, right: 8),
                child: Text('• ${e['name']} : ${e['error'] ?? ''}',
                    maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.danger, fontSize: 11.5)),
              ),
            if (status['error'] != null)
              Text('${status['error']}', style: const TextStyle(color: AppColors.danger, fontSize: 11.5)),
          ],
        ]),
      ),
    );
  }
}

/// Choix du dossier de destination dans /userdata/roms.
class _SystemPicker extends StatefulWidget {
  final SshService ssh;
  final String suggested;
  const _SystemPicker({required this.ssh, required this.suggested});

  @override
  State<_SystemPicker> createState() => _SystemPickerState();
}

class _SystemPickerState extends State<_SystemPicker> {
  List<String> _systems = [];
  bool _loading = true;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final out = await _run(widget.ssh, r"find /userdata/roms -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort");
      _systems = out.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty && !s.startsWith('.')).toList();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final list = _systems.where((s) => s.toLowerCase().contains(q)).toList();
    if (q.isEmpty && list.remove(widget.suggested)) list.insert(0, widget.suggested);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.7,
        child: Column(children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Dossier de destination', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              autofocus: false,
              onChanged: (v) => setState(() => _q = v),
              decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search_rounded), hintText: 'Rechercher'),
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : list.isEmpty
                    ? const Center(child: Text('Aucun dossier trouvé.', style: TextStyle(color: AppColors.textMuted)))
                    : ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final s = list[i];
                          final sug = s == widget.suggested;
                          return ListTile(
                            dense: true,
                            leading: Icon(sug ? Icons.star_rounded : Icons.folder_rounded,
                                color: sug ? AppColors.warning : AppColors.textMuted, size: 20),
                            title: Text(s),
                            subtitle: Text('/userdata/roms/$s', style: const TextStyle(color: AppColors.textMuted, fontSize: 11)),
                            onTap: () => Navigator.pop(context, s),
                          );
                        },
                      ),
          ),
        ]),
      ),
    );
  }
}
