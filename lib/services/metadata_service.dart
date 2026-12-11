import 'dart:typed_data';
import 'dart:convert';
import 'ssh_service.dart';

/// Service de modification des métadonnées dans gamelist.xml.
///
/// - Lit les métadonnées d'un jeu (en lisant le gamelist.xml directement)
/// - Sauvegarde des modifications avec backup horodaté
/// - Notifie ES via reloadgames (appelant responsable)
class MetadataService {
  final SshService ssh;
  MetadataService(this.ssh);

  String _shQ(String s) => "'${s.replaceAll("'", "'\\''")}'";

  Future<String> _execDirect(String cmd) async {
    try {
      final session = await ssh.client!.execute(cmd);
      final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
      await session.done;
      return utf8.decode(bytes, allowMalformed: true).trim();
    } catch (_) { return ''; }
  }

  Future<void> _writeRemoteFile(String path, String content) async {
    // SFTP : pas de limite de taille (une longue commande « echo base64 »
    // fait couper la connexion par le serveur SSH de Batocera au-delà de ~9 Ko)
    await ssh.writeFileBytes(path, Uint8List.fromList(utf8.encode(content)));
  }

  /// Liste des balises éditables prises en charge.
  static const List<String> editableTags = [
    'name', 'desc', 'genre', 'rating', 'releasedate',
    'developer', 'publisher', 'players', 'lang', 'region', 'favorite',
  ];

  /// Lit les métadonnées actuelles d'un jeu depuis gamelist.xml.
  /// Renvoie une map des balises présentes (les absentes ne sont pas dans la map).
  Future<Map<String, String>> readMetadata(String systemName, String romPath) async {
    final gamelist = '/userdata/roms/$systemName/gamelist.xml';

    const script = r'''
import xml.etree.ElementTree as ET, sys, os, json
gl = sys.argv[1]; rp = sys.argv[2]; rb = os.path.basename(rp)
tags = ['name','desc','genre','rating','releasedate','developer','publisher','players','lang','region','favorite']
out = {}
try:
    if os.path.exists(gl):
        t = ET.parse(gl)
        # Chemin complet d'abord (jeux homonymes dans des sous-dossiers), puis nom de fichier
        rel = os.path.normpath(os.path.relpath(rp, os.path.dirname(gl)) if rp.startswith('/') else rp)
        games = [g for g in t.getroot().findall('game') if g.find('path') is not None and g.find('path').text]
        target = next((g for g in games if os.path.normpath(g.find('path').text) == rel), None)
        if target is None:
            target = next((g for g in games if os.path.basename(g.find('path').text) == rb), None)
        if target is not None:
            for tag in tags:
                e = target.find(tag)
                if e is not None and e.text is not None:
                    out[tag] = e.text
except Exception:
    pass
print(json.dumps(out))
''';
    final tmpScript = '/tmp/.batoremote_read_${DateTime.now().millisecondsSinceEpoch}.py';
    await _writeRemoteFile(tmpScript, script);
    final result = await _execDirect(
      'python3 ${_shQ(tmpScript)} ${_shQ(gamelist)} ${_shQ(romPath)} 2>&1; rm -f ${_shQ(tmpScript)}',
    );
    try {
      final data = jsonDecode(result) as Map<String, dynamic>;
      return data.map((k, v) => MapEntry(k, v.toString()));
    } catch (_) {
      return {};
    }
  }

  /// Crée un backup du gamelist.xml :
  /// /userdata/roms/<system>/backup_gamelist.xml (écrasé à chaque sauvegarde)
  /// La date du backup est ajoutée comme commentaire au début du fichier.
  Future<bool> backupGamelist(String systemName) async {
    final gamelist = '/userdata/roms/$systemName/gamelist.xml';
    final backup = '/userdata/roms/$systemName/backup_gamelist.xml';
    final now = DateTime.now();
    final ts = '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}:'
        '${now.minute.toString().padLeft(2, '0')}';
    // Le script Python : copie le fichier + insère un commentaire de backup
    const pyScript = '''
import sys, re
src_path, dst_path, ts = sys.argv[1], sys.argv[2], sys.argv[3]
try:
    src = open(src_path, 'r', encoding='utf-8').read()
    cmt = '<!-- backup created on ' + ts + ' -->\\n'
    if re.match(r'\\s*<\\?xml', src):
        out = re.sub(r'(<\\?xml[^?]*\\?>\\n?)', lambda m: m.group(1) + cmt, src, count=1)
    else:
        out = cmt + src
    open(dst_path, 'w', encoding='utf-8').write(out)
    print('OK')
except Exception as e:
    print('NO:' + str(e))
''';
    // Encode le script en base64 pour éviter tous les problèmes de quoting
    final scriptB64 = base64.encode(utf8.encode(pyScript));
    final result = await _execDirect(
      '[ -f ${_shQ(gamelist)} ] && '
      'echo $scriptB64 | base64 -d | python3 - ${_shQ(gamelist)} ${_shQ(backup)} ${_shQ(ts)} '
      '|| echo NO',
    );
    return result.contains('OK');
  }

  /// Écrit/met à jour les balises métadonnées d'un jeu dans gamelist.xml.
  /// Une valeur vide supprime la balise. Toute autre valeur est définie.
  Future<bool> writeMetadata(
      String systemName, String romPath, String gameName, Map<String, String> tags) async {
    final gamelist = '/userdata/roms/$systemName/gamelist.xml';
    final tagsJson = jsonEncode(tags);
    // Encode tagsJson en base64 et l'embarque dans le script pour éviter tout
    // problème de quoting shell (apostrophes, parenthèses, args longs…).
    final tagsB64 = base64.encode(utf8.encode(tagsJson));
    final script = '''
import xml.etree.ElementTree as ET, sys, os, json, base64
gl = sys.argv[1]; rp = sys.argv[2]; rb = os.path.basename(rp); gameName = sys.argv[3]
tagsJson = base64.b64decode("$tagsB64").decode("utf-8")
try:
    tags = json.loads(tagsJson)
    if not os.path.exists(gl):
        root = ET.Element("gameList")
        tree = ET.ElementTree(root)
    else:
        tree = ET.parse(gl)
        root = tree.getroot()
    target = None
    # Chemin complet d'abord (jeux homonymes dans des sous-dossiers), puis nom de fichier
    rel = os.path.normpath(os.path.relpath(rp, os.path.dirname(gl)) if rp.startswith("/") else rp)
    games = [g for g in root.findall("game") if g.find("path") is not None and g.find("path").text]
    for g in games:
        if os.path.normpath(g.find("path").text) == rel:
            target = g; break
    if target is None:
        for g in games:
            if os.path.basename(g.find("path").text) == rb:
                target = g; break
    if target is None:
        target = ET.SubElement(root, "game")
        pe = ET.SubElement(target, "path"); pe.text = "./" + rb
        ne = ET.SubElement(target, "name"); ne.text = gameName
    for tag, val in tags.items():
        existing = target.find(tag)
        if tag == "favorite" and val.lower() == "false":
            if existing is not None:
                target.remove(existing)
            continue
        if val == "":
            if existing is not None:
                target.remove(existing)
        else:
            if existing is None:
                existing = ET.SubElement(target, tag)
            existing.text = val
    try:
        ET.indent(tree, space="\\t")
    except AttributeError:
        pass
    tree.write(gl, encoding="utf-8", xml_declaration=True)
    print("OK")
except Exception as e:
    print("ERR:" + str(e))
''';
    final tmpScript = '/tmp/.batoremote_meta_${DateTime.now().millisecondsSinceEpoch}.py';
    await _writeRemoteFile(tmpScript, script);
    final result = await _execDirect(
      'python3 ${_shQ(tmpScript)} ${_shQ(gamelist)} ${_shQ(romPath)} ${_shQ(gameName)} 2>&1; rm -f ${_shQ(tmpScript)}',
    );
    return result.contains('OK');
  }

  /// Demande à ES de relire les gamelist.xml depuis le disque.
  Future<void> reloadEsGamelist() async {
    try {
      await _execDirect("curl -s http://127.0.0.1:1234/reloadgames >/dev/null 2>&1");
    } catch (_) {}
  }

  /// Vérifie si un jeu tourne actuellement.
  Future<bool> isGameRunning() async {
    final raw = await _execDirect('curl -s http://127.0.0.1:1234/runningGame');
    return raw.isNotEmpty && !raw.contains('"msg"');
  }

  /// Tue le jeu en cours.
  Future<void> killRunningGame() async {
    await _execDirect('curl -s http://127.0.0.1:1234/emukill');
    await Future.delayed(const Duration(seconds: 2));
  }
}
