import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';

import 'ssh_service.dart';

// Scraper ScreenScraper depuis le téléphone, sur le modèle du scraper
// d'EmulationStation (même API, mêmes choix de médias, mêmes noms de fichiers).
// Le scraper intégré à ES n'est pas pilotable de l'extérieur (ni commande ni
// API) et ses identifiants développeur sont secrets : l'appli utilise donc
// l'identifiant développeur de l'utilisateur (saisi une fois) et son compte
// ScreenScraper lu dans la configuration de Batocera.

/// Plateforme (balise <platform> d'es_systems.cfg) → identifiant ScreenScraper
/// (table d'EmulationStation : PlatformId.cpp + ScreenScraper.cpp).
const Map<String, int> kScreenScraperPlatforms = {
  '3do': 29, '3ds': 17, 'actionmax': 81, 'adam': 89, 'advision': 78, 'amiga': 64, 'amigacd32': 130,
  'amigacdtv': 129, 'amstradcpc': 65, 'apple2': 86, 'apple2gs': 217, 'arcade': 75, 'arcadia': 94,
  'archimedes': 84, 'arduboy': 263, 'astrocade': 44, 'astrocde': 44, 'atari2600': 26, 'atari5200': 40,
  'atari7800': 41, 'atari800': 43, 'atarijaguar': 27, 'atarijaguarcd': 171, 'atarilynx': 28, 'atarist': 42,
  'atom': 36, 'atomiswave': 53, 'bbc': 37, 'bbcmicro': 37, 'bk': 93, 'c16': 99, 'c20': 73, 'c64': 66,
  'camplynx': 88, 'cassettevision': 300, 'cavestory': 135, 'cdi': 133, 'channelf': 80, 'coco': 144,
  'colecovision': 48, 'cpet': 240, 'cplus4': 99, 'creativision': 241, 'crvision': 241, 'daphne': 49,
  'dragon32': 91, 'dreamcast': 23, 'easyrpg': 231, 'electron': 85, 'fds': 106, 'fm7': 97, 'fmtowns': 253,
  'fpinball': 199, 'gamate': 266, 'gameandwatch': 52, 'gamecom': 121, 'gamegear': 21, 'gamepock': 95,
  'gb': 9, 'gb2players': 9, 'gba': 12, 'gbc': 10, 'gbc2players': 10, 'gc': 13, 'genesis': 1, 'gmaster': 103,
  'gp32': 101, 'gx4000': 87, 'intellivision': 115, 'j2me': 302, 'jaguar': 27, 'lcdgames': 75, 'loopy': 98,
  'lowresnx': 244, 'lutro': 206, 'macintosh': 146, 'mastersystem': 2, 'megacd': 20, 'megadrive': 1,
  'megaduck': 90, 'model3': 55, 'moonlight': 138, 'msx': 113, 'msx2': 116, 'msx2+': 117, 'msx2turbor': 118,
  'multivision': 109, 'n3ds': 17, 'n64': 14, 'n64dd': 122, 'naomi': 56, 'nds': 15, 'neogeo': 142,
  'neogeocd': 70, 'nes': 3, 'ngage': 30, 'ngp': 25, 'ngpc': 82, 'o2em': 104, 'odyssey2': 104, 'openbor': 214,
  'oric': 131, 'oricatmos': 131, 'palm': 219, 'pc': 135, 'pc88': 221, 'pc98': 208, 'pcarcade': 269,
  'pcengine': 31, 'pcenginecd': 114, 'pcfx': 72, 'pet': 240, 'pico': 250, 'pico8': 234, 'pokemini': 211,
  'prboom': 135, 'ps2': 58, 'ps3': 59, 'ps4': 60, 'psp': 61, 'psvita': 62, 'psx': 57, 'pv1000': 74,
  'samcoupe': 213, 'satellaview': 107, 'saturn': 22, 'scummvm': 123, 'scv': 67, 'sega32x': 19,
  'sg-1000': 109, 'sg1000': 109, 'sgb': 127, 'snes': 4, 'snes-msu1': 210, 'solarus': 223, 'sonicretro': 0,
  'spectravideo': 218, 'sufami': 108, 'supergrafx': 105, 'supervision': 207, 'supracan': 100, 'switch': 225,
  'teknoparrot': 269, 'thomson': 141, 'ti99': 205, 'ti99_4a': 205, 'tic80': 222, 'trs-80': 144,
  'tyrquake': 135, 'uzebox': 216, 'vc4000': 281, 'vectrex': 102, 'vic20': 73, 'videopac': 104,
  'vircon32': 272, 'virtualboy': 11, 'vpinball': 198, 'vsmile': 120, 'wasm4': 262, 'watara': 207, 'wii': 16,
  'wiiu': 18, 'windows': 138, 'wonderswan': 45, 'wonderswancolor': 46, 'x1': 220, 'x68000': 79, 'xbox': 32,
  'xbox360': 33, 'xegs': 43, 'zx81': 77, 'zxspectrum': 76,
};

/// Identifiants ScreenScraper gardés sur le téléphone.
class ScreenScraperPrefs {
  static Future<SharedPreferences> get _p => SharedPreferences.getInstance();

  /// Identifiant développeur de l'appli, intégré à la compilation (secrets
  /// GitHub SS_DEVID / SS_DEVPASS, jamais dans le code source).
  static const builtInId = String.fromEnvironment('SS_DEVID');
  static const _builtInPass = String.fromEnvironment('SS_DEVPASS');
  static bool get hasBuiltIn => builtInId.isNotEmpty && _builtInPass.isNotEmpty;

  /// Identifiant perso s'il est saisi, sinon celui de l'appli.
  static Future<(String, String)> dev() async {
    final (id, pw) = await personalDev();
    if (id.isNotEmpty && pw.isNotEmpty) return (id, pw);
    return (builtInId, _builtInPass);
  }

  static Future<(String, String)> personalDev() async {
    final p = await _p;
    return (p.getString('ss_devid') ?? '', p.getString('ss_devpass') ?? '');
  }

  static Future<void> setDev(String id, String pass) async {
    final p = await _p;
    await p.setString('ss_devid', id.trim());
    await p.setString('ss_devpass', pass.trim());
  }

  /// Compte utilisateur de secours (si Batocera n'en a pas).
  static Future<(String, String)> user() async {
    final p = await _p;
    return (p.getString('ss_user') ?? '', p.getString('ss_pass') ?? '');
  }

  static Future<void> setUser(String user, String pass) async {
    final p = await _p;
    await p.setString('ss_user', user.trim());
    await p.setString('ss_pass', pass.trim());
  }
}

/// Réglages lus sur la Batocera pour un jeu.
class ScrapeContext {
  final String user, pass;
  final String language; // ex. fr
  final String region; // ex. eu
  final String imageSrc, thumbSrc, logoSrc;
  final Set<String> wanted; // médias cochés par défaut (réglages du scraper d'ES)
  final int? systemId;
  final String md5, crc;
  final int size;
  final bool isDir;
  final int resize; // ScraperResizeWidth d'ES (640 par défaut, 0 = pas de réduction)
  const ScrapeContext({
    required this.user,
    required this.pass,
    required this.language,
    required this.region,
    required this.imageSrc,
    required this.thumbSrc,
    required this.logoSrc,
    required this.wanted,
    required this.systemId,
    required this.md5,
    required this.crc,
    required this.size,
    required this.isDir,
    this.resize = 640,
    this.existing = const {},
  });
  final Map<String, String> existing; // médias déjà présents pour ce jeu (balise → chemin)

  /// Le jeu a déjà ce média (le logo compte en wheel comme en marquee).
  bool hasMedia(String tag) =>
      existing.containsKey(tag) || (tag == 'marquee' && existing.containsKey('wheel'));
}

/// Un média proposé par ScreenScraper.
class ScrapeMedia {
  final String tag; // balise gamelist : image, thumbnail, marquee, video…
  final String url;
  final String format; // extension sans point
  final String ssType; // type ScreenScraper (ss, box-2D, wheel…)
  final String region;
  const ScrapeMedia(this.tag, this.url, this.format, this.ssType, [this.region = '']);

  ScrapeMedia withUrl(String u) => ScrapeMedia(tag, u, format, ssType, region);
  ScrapeMedia asTag(String t) => ScrapeMedia(t, url, format, ssType, region);
}

/// Un jeu trouvé.
class ScrapeResult {
  final String id;
  final String name;
  final String system;
  final String desc;
  final String genre;
  final String releaseDate; // format gamelist : 19920101T000000
  final String year;
  final String developer;
  final String publisher;
  final String players;
  final String rating; // 0..1
  final Map<String, ScrapeMedia> medias; // par balise gamelist
  final String previewUrl; // jaquette ou capture pour la liste
  final bool exact; // trouvé par l'empreinte / le nom de fichier
  final List rawMedias; // tous les médias proposés (pour choisir une variante)
  const ScrapeResult({
    required this.id,
    required this.name,
    required this.system,
    required this.desc,
    required this.genre,
    required this.releaseDate,
    required this.year,
    required this.developer,
    required this.publisher,
    required this.players,
    required this.rating,
    required this.medias,
    required this.previewUrl,
    required this.exact,
    this.rawMedias = const [],
  });

  /// Balises texte à écrire dans le gamelist.
  Map<String, String> get textTags => {
        if (name.isNotEmpty) 'name': name,
        if (desc.isNotEmpty) 'desc': desc,
        if (genre.isNotEmpty) 'genre': genre,
        if (releaseDate.isNotEmpty) 'releasedate': releaseDate,
        if (developer.isNotEmpty) 'developer': developer,
        if (publisher.isNotEmpty) 'publisher': publisher,
        if (players.isNotEmpty) 'players': players,
        if (rating.isNotEmpty) 'rating': rating,
      };
}

class ScreenScraperException implements Exception {
  final String message;
  final bool credentials; // identifiants à vérifier
  const ScreenScraperException(this.message, {this.credentials = false});
  @override
  String toString() => message;
}

// ── Script exécuté sur la Batocera (envoyé par l'entrée standard) ──
const _ctxScript = r'''
import sys, os, json, glob, hashlib, zlib
import xml.etree.ElementTree as ET
system, rom = sys.argv[1], sys.argv[2]
out = {}
try:
    st = {}
    try:
        root = ET.parse('/userdata/system/configs/emulationstation/es_settings.cfg').getroot()
        for e in root.iter():
            if e.get('name') is not None and e.get('value') is not None:
                st[e.get('name')] = e.get('value')
    except Exception:
        pass
    out['settings'] = {k: v for k, v in st.items() if k.startswith('Scra') or k.startswith('ScreenScraper')}
    lang = ''
    try:
        for l in open('/userdata/system/batocera.conf', encoding='utf-8', errors='replace'):
            l = l.strip()
            if l.startswith('system.language='):
                lang = l.split('=', 1)[1].strip()
    except Exception:
        pass
    out['language'] = lang
    plat = ''
    for f in ['/usr/share/emulationstation/es_systems.cfg'] + sorted(glob.glob('/userdata/system/configs/emulationstation/es_systems_*.cfg')):
        try:
            for s in ET.parse(f).getroot().iter('system'):
                if (s.findtext('name') or '').strip() == system and s.findtext('platform'):
                    plat = s.findtext('platform').strip()
        except Exception:
            pass
    out['platforms'] = [p.strip() for p in plat.split(',') if p.strip()]
    out['isdir'] = bool(rom) and os.path.isdir(rom)
    size = 0 if (out['isdir'] or not rom or not os.path.exists(rom)) else os.path.getsize(rom)
    out['size'] = size
    md5 = crc = ''
    if 0 < size <= 128 * 1024 * 1024:
        h = hashlib.md5(); c = 0
        with open(rom, 'rb') as fh:
            while True:
                b = fh.read(1 << 20)
                if not b:
                    break
                h.update(b); c = zlib.crc32(b, c)
        md5 = h.hexdigest().upper(); crc = '%08X' % (c & 0xffffffff)
    out['md5'] = md5; out['crc'] = crc
    # media already present for this game (tag -> path), file must exist
    ex = {}
    if rom and system:
        gl = '/userdata/roms/%s/gamelist.xml' % system
        base = os.path.dirname(gl)
        rb = os.path.basename(rom.rstrip('/'))
        try:
            for g in ET.parse(gl).getroot().findall('game'):
                pth = (g.findtext('path') or '').strip()
                if os.path.basename(pth.rstrip('/')) != rb:
                    continue
                for t in ('image', 'thumbnail', 'marquee', 'wheel', 'video', 'fanart', 'boxback',
                          'manual', 'map', 'titleshot', 'bezel'):
                    v = (g.findtext(t) or '').strip()
                    if not v:
                        continue
                    full = v if v.startswith('/') else os.path.join(base, v[2:] if v.startswith('./') else v)
                    if os.path.exists(full):
                        ex[t] = v
                break
        except Exception:
            pass
    out['existing'] = ex
except Exception as e:
    out['error'] = str(e)
sys.stdout.write(json.dumps(out) + '\n')
''';

// Téléchargement des médias choisis directement sur la Batocera, au même
// endroit que les médias déjà présents (même jeu, sinon convention du système)
const _dlScript = r'''
import sys, os, json, urllib.request, shutil, collections
import xml.etree.ElementTree as ET
req = json.loads(sys.stdin.readline())
gl, rom, jobs = req['gamelist'], req['rom'], req['jobs']
base = os.path.dirname(gl)
rstem = os.path.splitext(os.path.basename(rom.rstrip('/')))[0]
games = []
try:
    games = [g for g in ET.parse(gl).getroot().findall('game')
             if g.find('path') is not None and g.find('path').text]
except Exception:
    pass

def rel_of(p):
    p = p.strip()
    if p.startswith('./'):
        p = p[2:]
    elif p.startswith(base + '/'):
        p = p[len(base) + 1:]
    return p

def find_game():
    rb = os.path.basename(rom.rstrip('/'))
    rel = os.path.normpath(os.path.relpath(rom, base)) if rom.startswith('/') else rom
    for g in games:
        if os.path.normpath(g.find('path').text) == rel:
            return g
    for g in games:
        if os.path.basename(g.find('path').text.rstrip('/')) == rb:
            return g
    return None

me = find_game()

def convention(tag, folder, suffix):
    # folder and naming most used by the other games of the system
    dirs, names = collections.Counter(), collections.Counter()
    for g in games:
        e = g.find(tag)
        if e is None or not e.text or g is me:
            continue
        p = rel_of(e.text)
        d, f = os.path.split(p)
        if not d or p.startswith('/'):
            continue
        dirs[d] += 1
        gstem = os.path.splitext(os.path.basename(g.find('path').text.rstrip('/')))[0]
        fstem = os.path.splitext(f)[0]
        if fstem == gstem:
            names[''] += 1
        elif fstem.startswith(gstem + '-'):
            names['-' + fstem[len(gstem) + 1:]] += 1
        else:
            names['?'] += 1
    d = dirs.most_common(1)[0][0] if dirs else folder
    n = names.most_common(1)[0][0] if names else '-' + suffix
    if n == '?':
        n = '-' + suffix
    return d, n

res = {}
for j in jobs:
    tag, ext = j['tag'], j['ext']
    old = None
    try:
        e = me.find(tag) if me is not None else None
        if e is not None and e.text and not rel_of(e.text).startswith('/'):
            # same place and same name as the media already there
            old = rel_of(e.text)
            relp = os.path.splitext(old)[0] + '.' + ext
        else:
            d, n = convention(tag, j['folder'], j['suffix'])
            relp = d + '/' + rstem + n + '.' + ext
        dest = os.path.join(base, relp)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        tmp = dest + '.part'
        rq = urllib.request.Request(j['url'], headers={'User-Agent': 'foclabroc-remote'})
        with urllib.request.urlopen(rq, timeout=90) as r, open(tmp, 'wb') as f:
            shutil.copyfileobj(r, f)
        if os.path.getsize(tmp) < 64:
            head = open(tmp, 'rb').read()
            os.remove(tmp)
            raise Exception(head.decode('utf-8', 'replace').strip() or 'empty')
        os.replace(tmp, dest)
        if old and os.path.normpath(old) != os.path.normpath(relp):
            try:
                os.remove(os.path.join(base, old))
            except Exception:
                pass
        res[tag] = './' + relp
    except Exception as ex:
        res[tag] = 'err: %s' % ex
sys.stdout.write(json.dumps(res) + '\n')
''';

/// Remplaçable dans les tests (aucune connexion SSH ni réseau).
Future<String> Function(String cmd, String stdin)? screenScraperSshOverride;
Future<(int, String)> Function(Uri uri)? screenScraperHttpOverride;

String _shQ(String s) => "'${s.replaceAll("'", "'\\''")}'";

class ScreenScraperService {
  final SshService ssh;
  ScreenScraperService(this.ssh);

  static const _base = 'https://api.screenscraper.fr/api2';
  static const _soft = 'foclabroc-remote';

  Future<String> _sshStdin(String cmd, String stdin) async {
    final o = screenScraperSshOverride;
    if (o != null) return o(cmd, stdin);
    final client = ssh.client;
    if (client == null || !ssh.isConnected) throw const ScreenScraperException('Non connecté à la Batocera');
    final session = await client.execute(cmd);
    final reading = session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
    session.stdin.add(Uint8List.fromList(utf8.encode(stdin)));
    await session.stdin.close();
    final bytes = await reading.timeout(const Duration(minutes: 5));
    return utf8.decode(bytes, allowMalformed: true).trim();
  }

  Map<String, dynamic> _lastJson(String out) {
    final i = out.lastIndexOf('\n{');
    final s = i >= 0 ? out.substring(i + 1) : out.substring(out.indexOf('{').clamp(0, out.length));
    return jsonDecode(s) as Map<String, dynamic>;
  }

  /// Lit les réglages du scraper d'ES, la plateforme du système et
  /// l'empreinte de la ROM (md5 / crc / taille, comme ES).
  Future<ScrapeContext> loadContext(String system, String romPath) async {
    final out = await _sshStdin(
        'f=/tmp/.foclabroc_ssctx_\$\$.py; cat > "\$f" && python3 "\$f" ${_shQ(system)} ${_shQ(romPath)} 2>&1; rm -f "\$f"',
        _ctxScript);
    Map<String, dynamic> d;
    try {
      d = _lastJson(out);
    } catch (_) {
      throw ScreenScraperException('Lecture des réglages de la Batocera impossible : ${out.split('\n').last}');
    }
    final st = ((d['settings'] as Map?) ?? const {}).map((k, v) => MapEntry(k.toString(), v.toString()));
    bool b(String k, bool def) => st.containsKey(k) ? st[k] == 'true' : def;
    // langue / région comme ES (ScreenScraperRequest::processGame)
    final full = (d['language'] ?? '').toString();
    var lang = 'en', region = 'us';
    if (full.isNotEmpty) {
      final parts = full.split('_');
      lang = parts.first.toLowerCase();
      region = parts.length > 1 ? parts[1].toLowerCase() : region;
      if (lang == 'es' && region == 'mx') {
        region = 'mx';
      } else if (lang == 'pt' && region == 'br') {
        region = 'br';
      } else if (const {'fr', 'es', 'ca', 'el', 'hu', 'it', 'sv', 'uk', 'gr', 'no', 'sw', 'nl', 'de', 'pl'}
          .contains(lang)) {
        region = 'eu';
      }
    }
    final override = (st['ScraperRegion'] ?? '').toLowerCase();
    int? sysId;
    for (final p in ((d['platforms'] as List?) ?? const [])) {
      final id = kScreenScraperPlatforms[p.toString().toLowerCase()];
      if (id != null && id > 0) {
        sysId = id;
        break;
      }
    }
    var user = st['ScreenScraperUser'] ?? '';
    var pass = st['ScreenScraperPass'] ?? '';
    if (user.isEmpty || pass.isEmpty) {
      final (u, p) = await ScreenScraperPrefs.user();
      user = u;
      pass = p;
    }
    final thumb = st['ScrapperThumbSrc'] ?? 'box-2D';
    final image = st['ScrapperImageSrc'] ?? 'ss';
    final logo = st['ScrapperLogoSrc'] ?? 'wheel';
    return ScrapeContext(
      user: user,
      pass: pass,
      language: lang,
      region: override.isNotEmpty ? override : region,
      imageSrc: image,
      thumbSrc: thumb,
      logoSrc: logo,
      wanted: {
        if (image.isNotEmpty) 'image',
        if (thumb.isNotEmpty && thumb != image) 'thumbnail',
        if (logo.isNotEmpty) 'marquee',
        if (b('ScrapeVideos', false)) 'video',
        if (b('ScrapeFanart', false)) 'fanart',
        if (b('ScrapeBoxBack', false)) 'boxback',
        if (b('ScrapeManual', false)) 'manual',
        if (b('ScrapeMap', false)) 'map',
        if (b('ScrapeTitleShot', false)) 'titleshot',
        if (b('ScrapeBezel', false)) 'bezel',
      },
      systemId: sysId,
      md5: (d['md5'] ?? '').toString(),
      crc: (d['crc'] ?? '').toString(),
      size: int.tryParse('${d['size']}') ?? 0,
      isDir: d['isdir'] == true,
      resize: int.tryParse(st['ScraperResizeWidth'] ?? '') ?? int.tryParse(st['ScraperResizeHeight'] ?? '') ?? 640,
      existing: ((d['existing'] as Map?) ?? const {}).map((k, v) => MapEntry(k.toString(), v.toString())),
    );
  }

  Future<Map<String, String>> _auth(ScrapeContext c) async {
    final (devId, devPass) = await ScreenScraperPrefs.dev();
    if (devId.isEmpty || devPass.isEmpty) {
      throw const ScreenScraperException('Identifiant développeur ScreenScraper manquant : saisis-le dans les réglages du scraper.', credentials: true);
    }
    return {
      'devid': devId,
      'devpassword': devPass,
      'softname': _soft,
      'output': 'json',
      if (c.user.isNotEmpty && c.pass.isNotEmpty) 'ssid': c.user,
      if (c.user.isNotEmpty && c.pass.isNotEmpty) 'sspassword': c.pass,
    };
  }

  Future<Map<String, dynamic>?> _get(String endpoint, Map<String, String> params) async {
    final uri = Uri.parse('$_base/$endpoint').replace(queryParameters: params);
    int code;
    String body;
    final o = screenScraperHttpOverride;
    if (o != null) {
      (code, body) = await o(uri);
    } else {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      try {
        final req = await client.getUrl(uri);
        req.headers.set('User-Agent', _soft);
        final resp = await req.close().timeout(const Duration(seconds: 45));
        code = resp.statusCode;
        body = await resp.transform(utf8.decoder).join();
      } on TimeoutException {
        throw const ScreenScraperException('ScreenScraper ne répond pas (serveur surchargé ?). Réessaie dans un moment.');
      } on SocketException {
        throw const ScreenScraperException('Pas d\'accès internet depuis le téléphone.');
      } finally {
        client.close();
      }
    }
    if (code == 404) return null; // jeu non trouvé
    if (code != 200) throw ScreenScraperException(_httpError(code, body), credentials: code == 401 || code == 403);
    try {
      return jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      // réponse texte (erreur) au lieu du JSON
      final t = body.trim();
      if (t.isEmpty || t.toLowerCase().contains('erreur') || t.toLowerCase().contains('error')) {
        throw ScreenScraperException(t.isEmpty ? 'Réponse vide de ScreenScraper' : (t.length > 200 ? t.substring(0, 200) : t));
      }
      return null;
    }
  }

  String _httpError(int code, String body) {
    switch (code) {
      case 400:
        return 'Requête refusée par ScreenScraper (paramètres incomplets).';
      case 401:
        return 'API ScreenScraper fermée aux non-membres pour le moment (serveur saturé) : renseigne ton compte ScreenScraper dans Batocera ou dans l\'appli.';
      case 403:
        return 'Identifiants refusés par ScreenScraper : vérifie l\'identifiant développeur et ton compte.';
      case 423:
        return 'API ScreenScraper fermée pour le moment (maintenance ou surcharge).';
      case 426:
        return 'Logiciel refusé par ScreenScraper (identifiant développeur bloqué).';
      case 429:
        return 'Trop de requêtes simultanées : patiente quelques secondes.';
      case 430:
        return 'Quota journalier ScreenScraper atteint pour ton compte.';
      case 431:
        return 'Trop de jeux non trouvés aujourd\'hui : quota ScreenScraper atteint.';
      default:
        final t = body.trim();
        return 'ScreenScraper : HTTP $code${t.isNotEmpty && t.length < 160 ? ' — $t' : ''}';
    }
  }

  /// Recherche : correspondance exacte (empreinte + nom de fichier, comme ES)
  /// puis recherche par nom. Les doublons sont retirés.
  Future<List<ScrapeResult>> search(ScrapeContext c, {required String romPath, required String query}) async {
    final auth = await _auth(c);
    final results = <ScrapeResult>[];
    final seen = <String>{};
    final file = romPath.split('/').last;
    if (!c.isDir) {
      final exact = await _get('jeuInfos.php', {
        ...auth,
        'romnom': file,
        'romtype': 'rom',
        if (c.md5.isNotEmpty) 'md5': c.md5,
        if (c.crc.isNotEmpty) 'crc': c.crc,
        'romtaille': '${c.size}',
        if (c.systemId != null) 'systemeid': '${c.systemId}',
      });
      final jeu = exact?['response']?['jeu'];
      if (jeu is Map<String, dynamic> && (jeu['id'] ?? '').toString().isNotEmpty) {
        final r = parseGame(jeu, c, exact: true);
        results.add(r);
        seen.add(r.id);
      }
    }
    final q = query.trim();
    if (q.isNotEmpty) {
      final found = await _get('jeuRecherche.php', {
        ...auth,
        'recherche': q,
        if (c.systemId != null) 'systemeid': '${c.systemId}',
      });
      final jeux = found?['response']?['jeux'];
      if (jeux is List) {
        for (final j in jeux) {
          if (j is! Map<String, dynamic>) continue;
          final id = (j['id'] ?? '').toString();
          if (id.isEmpty || id == '0' || seen.contains(id)) continue;
          seen.add(id);
          results.add(parseGame(j, c));
        }
      }
    }
    return results;
  }

  // ── Lecture d'un jeu (tolérante : liste de {region|langue, text}) ──
  static String _text(dynamic v) {
    if (v == null) return '';
    if (v is Map) return (v['text'] ?? '').toString().trim();
    return v.toString().trim();
  }

  static String _pick(dynamic list, String attr, List<String> order) {
    if (list is Map) return _text(list);
    if (list is! List) return _text(list);
    for (final want in order) {
      for (final e in list) {
        if (e is Map && (e[attr] ?? '').toString() == want) {
          final t = _text(e);
          if (t.isNotEmpty) return t;
        }
      }
    }
    for (final e in list) {
      final t = _text(e);
      if (t.isNotEmpty) return t;
    }
    return '';
  }

  static List<String> _ripList(String src) {
    switch (src) {
      case 'ss':
        return ['ss', 'sstitle'];
      case 'sstitle':
        return ['sstitle', 'ss'];
      case 'mixrbv1':
      case 'mixrbv':
        return ['mixrbv1', 'mixrbv2'];
      case 'mixrbv2':
        return ['mixrbv2', 'mixrbv1'];
      case 'box-2D':
        return ['box-2D', 'box-3D'];
      case 'box-3D':
        return ['box-3D', 'box-2D'];
      case 'wheel':
        return ['wheel', 'wheel-hd', 'wheel-steel', 'wheel-carbon', 'screenmarqueesmall', 'screenmarquee'];
      case 'wheel-hd':
        return ['wheel-hd', 'wheel', 'wheel-steel', 'wheel-carbon', 'screenmarqueesmall', 'screenmarquee'];
      case 'marquee':
        return ['screenmarqueesmall', 'screenmarquee', 'wheel', 'wheel-hd', 'wheel-steel', 'wheel-carbon'];
      case 'video':
        return ['video-normalized', 'video'];
    }
    return [src];
  }

  static ScrapeMedia? _media(List medias, String tag, List<String> types, ScrapeContext c) {
    final regions = [c.language, c.region, 'wor', 'us', 'eu', 'jp', 'ss', 'cus', ''];
    for (final t in types) {
      final ofType = medias.whereType<Map>().where((m) => (m['type'] ?? '').toString() == t).toList();
      if (ofType.isEmpty) continue;
      for (final r in regions) {
        for (final m in ofType) {
          if ((m['region'] ?? '').toString() == r && (m['url'] ?? '').toString().isNotEmpty) {
            return ScrapeMedia(tag, m['url'].toString(), (m['format'] ?? '').toString(), t, r);
          }
        }
      }
      final any = ofType.firstWhere((m) => (m['url'] ?? '').toString().isNotEmpty, orElse: () => const {});
      if (any.isNotEmpty) {
        return ScrapeMedia(
            tag, any['url'].toString(), (any['format'] ?? '').toString(), t, (any['region'] ?? '').toString());
      }
    }
    return null;
  }

  static ScrapeResult parseGame(Map<String, dynamic> j, ScrapeContext c, {bool exact = false}) {
    final regionOrder = [c.region, 'wor', 'us', 'ss', 'eu', 'jp'];
    final name = _pick(j['noms'], 'region', regionOrder);
    final desc = _pick(j['synopsis'], 'langue', [c.language, 'en', 'wor']);
    // Genre principal + sous-genre, dans la langue puis en anglais (comme ES)
    String genreOf(String principale) {
      final gs = j['genres'];
      if (gs is! List) return '';
      for (final lg in [c.language, 'en']) {
        for (final g in gs) {
          if (g is! Map || (g['principale'] ?? '').toString() != principale) continue;
          final noms = g['noms'];
          final t = noms is List ? _pick(noms.where((n) => n is Map && n['langue'] == lg).toList(), 'langue', [lg])
              : ((g['langue'] ?? '') == lg ? _text(g) : '');
          if (t.isNotEmpty) return t;
        }
      }
      return '';
    }

    var genre = genreOf('1');
    final sub = genreOf('0');
    final slash = genre.indexOf('/');
    if (slash >= 0) genre = genre.substring(0, slash).trim();
    if (genre.isEmpty || sub.contains('/')) {
      genre = sub;
    } else if (sub.isNotEmpty) {
      genre = '$genre / $sub';
    }
    final date = _pick(j['dates'], 'region', regionOrder);
    String release = '';
    final dm = RegExp(r'^(\d{4})(?:-(\d{2}))?(?:-(\d{2}))?').firstMatch(date);
    if (dm != null) {
      release = '${dm.group(1)}${dm.group(2) ?? '01'}${dm.group(3) ?? '01'}T000000';
    }
    final noteRaw = _text(j['note']);
    final note = int.tryParse(noteRaw);
    final medias = (j['medias'] is List) ? j['medias'] as List : const [];
    final found = <String, ScrapeMedia>{};
    void add(String tag, List<String> types) {
      final m = _media(medias, tag, types, c);
      if (m != null) found[tag] = m;
    }

    add('image', _ripList(c.imageSrc));
    if (c.thumbSrc.isNotEmpty && c.thumbSrc != c.imageSrc) add('thumbnail', _ripList(c.thumbSrc));
    add('marquee', _ripList(c.logoSrc.isEmpty ? 'wheel' : c.logoSrc));
    add('video', _ripList('video'));
    add('fanart', ['fanart']);
    add('boxback', ['box-2D-back']);
    add('manual', ['manuel']);
    add('map', ['maps']);
    add('titleshot', ['sstitle']);
    add('bezel', ['bezel-16-9']);
    final preview = _media(medias, 'preview', ['box-2D', 'box-3D', 'ss', 'sstitle', 'wheel'], c)?.url ?? '';
    final sys = j['systeme'];
    return ScrapeResult(
      id: (j['id'] ?? '').toString(),
      name: name,
      system: sys is Map ? _text(sys) : '',
      desc: desc,
      genre: genre,
      releaseDate: release,
      year: dm?.group(1) ?? '',
      developer: _text(j['developpeur']).replaceAll('&nbsp;', ' '),
      publisher: _text(j['editeur']).replaceAll('&nbsp;', ' '),
      players: _text(j['joueurs']),
      rating: note == null ? '' : (note / 20).toStringAsFixed(2),
      medias: found,
      previewUrl: preview,
      exact: exact,
      rawMedias: medias,
    );
  }

  /// Types ScreenScraper proposés comme variantes pour chaque média.
  static const variantTypes = <String, List<String>>{
    'image': ['ss', 'sstitle', 'mixrbv1', 'mixrbv2', 'box-2D', 'box-3D'],
    'thumbnail': ['box-2D', 'box-3D', 'mixrbv1', 'mixrbv2', 'ss', 'sstitle'],
    'marquee': ['wheel', 'wheel-hd', 'wheel-steel', 'wheel-carbon', 'screenmarqueesmall', 'screenmarquee'],
    'wheel': ['wheel', 'wheel-hd', 'wheel-steel', 'wheel-carbon', 'screenmarqueesmall', 'screenmarquee'],
    'video': ['video-normalized', 'video'],
    'fanart': ['fanart'],
    'boxback': ['box-2D-back'],
    'manual': ['manuel'],
    'map': ['maps'],
    'titleshot': ['sstitle'],
    'bezel': ['bezel-16-9', 'bezel-4-3'],
  };

  /// Toutes les variantes d'un média (types voisins, toutes régions).
  static List<ScrapeMedia> variants(ScrapeResult r, String tag) {
    final types = variantTypes[tag] ?? const <String>[];
    final out = <ScrapeMedia>[];
    final seen = <String>{};
    for (final t in types) {
      for (final m in r.rawMedias.whereType<Map>()) {
        final url = (m['url'] ?? '').toString();
        if ((m['type'] ?? '').toString() != t || url.isEmpty || !seen.add(url)) continue;
        out.add(ScrapeMedia(tag, url, (m['format'] ?? '').toString(), t, (m['region'] ?? '').toString()));
      }
    }
    return out;
  }

  /// Réduction côté ScreenScraper, comme ES (ImageDownloadHandle) : seulement
  /// pour image, vignette, logo et écran titre en png / jpg.
  static ScrapeMedia resized(ScrapeMedia m, int px) {
    final ext = m.format.toLowerCase().replaceAll('.', '');
    if (px <= 0 || !const {'image', 'thumbnail', 'marquee', 'wheel', 'titleshot'}.contains(m.tag)) return m;
    if (!const {'png', 'jpg', 'jpeg'}.contains(ext) || m.url.contains('media=map')) return m;
    final u = Uri.tryParse(m.url);
    if (u == null) return m;
    return m.withUrl(u.replace(queryParameters: {
      ...u.queryParameters,
      'maxwidth': '$px',
      'maxheight': '$px',
    }).toString());
  }

  /// Quota du compte ScreenScraper (ssuserInfos.php).
  Future<Map<String, String>> quota(ScrapeContext c) async {
    final d = await _get('ssuserInfos.php', await _auth(c));
    final u = d?['response']?['ssuser'];
    if (u is! Map) return {};
    return u.map((k, v) => MapEntry(k.toString(), v is Map ? _text(v) : (v ?? '').toString()));
  }

  /// Dossier et suffixe de chaque média, comme Scraper::getSaveAsPath d'ES.
  static (String, String) folderSuffix(String tag) {
    switch (tag) {
      case 'thumbnail':
        return ('images', 'thumb');
      case 'marquee':
        return ('images', 'marquee');
      case 'video':
        return ('videos', 'video');
      case 'manual':
        return ('manuals', 'manual');
      case 'image':
        return ('images', 'image');
    }
    return ('images', tag);
  }

  /// Télécharge les médias sur la Batocera et renvoie, par balise, le chemin
  /// relatif à écrire dans le gamelist (null = échec). Emplacement : celui du
  /// média déjà présent pour ce jeu, sinon le dossier et le nommage les plus
  /// utilisés dans le système, sinon ceux du scraper d'ES.
  Future<Map<String, String?>> downloadMedias(
      String system, String romPath, List<ScrapeMedia> medias) async {
    if (medias.isEmpty) return {};
    final jobs = <Map<String, String>>[];
    for (final m in medias) {
      final (folder, suffix) = folderSuffix(m.tag);
      var ext = m.format.isNotEmpty ? m.format : 'png';
      if (ext.startsWith('.')) ext = ext.substring(1);
      jobs.add({'tag': m.tag, 'url': m.url, 'ext': ext, 'folder': folder, 'suffix': suffix});
    }
    final req = {'gamelist': '/userdata/roms/$system/gamelist.xml', 'rom': romPath, 'jobs': jobs};
    final out = await _sshStdin(
        'f=/tmp/.foclabroc_ssdl_\$\$.py; printf %s ${_shQ(base64.encode(utf8.encode(_dlScript)))} | base64 -d > "\$f" && python3 "\$f" 2>&1; rm -f "\$f"',
        '${jsonEncode(req)}\n');
    Map<String, dynamic> res;
    try {
      res = _lastJson(out);
    } catch (_) {
      return {for (final m in medias) m.tag: null};
    }
    return {
      for (final m in medias)
        m.tag: (res[m.tag] ?? '').toString().startsWith('./') ? res[m.tag].toString() : null,
    };
  }
}
