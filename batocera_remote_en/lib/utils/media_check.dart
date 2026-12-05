import 'dart:convert';
import '../services/ssh_service.dart';

/// Vérifie en UNE commande SSH quels médias (manuel, carte, vidéo…) existent
/// vraiment. L'API d'ES renvoie une route « /systems/…/media/<balise> » dès
/// que la balise est remplie dans le gamelist, même si le fichier a disparu :
/// un bouton basé sur la seule présence du champ s'allume à tort.
///
/// - chemin de fichier (/userdata/…, /usr/…) : fichier présent et non vide ;
/// - route de l'API : en-têtes HTTP (HEAD) avec statut 200 ET taille > 0
///   (fichier manquant = 200 vide, balise inconnue = 404).
///
/// Renvoie clé → disponible. En cas d'échec de la vérification, on garde
/// la présence du champ (pour ne pas masquer un média qui existe).
Future<Map<String, bool>> checkMediaAvailable(
    SshService ssh, Map<String, String?> media) async {
  final entries = {
    for (final e in media.entries)
      if ((e.value ?? '').trim().isNotEmpty && e.value != 'null') e.key: e.value!.trim(),
  };
  final result = {for (final k in media.keys) k: false};
  if (entries.isEmpty) return result;

  String q(String s) => "'${s.replaceAll("'", "'\\''")}'";
  String test(String key, String path) {
    if (path.startsWith('/usr/') || path.startsWith('/userdata/')) {
      return '([ -s ${q(path)} ] && echo $key=1 || echo $key=0)';
    }
    final url = path.startsWith('http') ? path : 'http://127.0.0.1:1234$path';
    return '(h=\$(curl -sI --max-time 6 ${q(url)} 2>/dev/null | tr -d "\\r"); '
        'code=\$(echo "\$h" | head -1 | cut -d" " -f2); '
        'len=\$(echo "\$h" | grep -i "^content-length" | tr -dc "0-9"); '
        '[ "\$code" = "200" ] && [ -n "\$len" ] && [ "\$len" -gt 0 ] && echo $key=1 || echo $key=0)';
  }

  try {
    final client = ssh.client;
    if (client == null) throw Exception('not connected');
    // Exécution directe (sans l'enveloppe bash -l -c '…' de execute) : les
    // chemins entre apostrophes la casseraient.
    final session = await client.execute(
        entries.entries.map((e) => test(e.key, e.value)).join('; '));
    final bytes = await session.stdout.fold<List<int>>([], (a, b) => a..addAll(b));
    session.stderr.drain();
    await session.done;
    final out = utf8.decode(bytes, allowMalformed: true);
    for (final k in entries.keys) {
      result[k] = RegExp('(^|\\n)$k=1').hasMatch(out);
    }
  } catch (_) {
    for (final k in entries.keys) {
      result[k] = true;
    }
  }
  return result;
}
