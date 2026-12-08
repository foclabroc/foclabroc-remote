import 'dart:io';
import 'package:path_provider/path_provider.dart';

// Cache des images (jaquettes, screenshots, logos) : dans le stockage interne
// de l'appli, qu'Android ne vide pas tout seul (contrairement au dossier
// temporaire utilisé avant la v3.34). Effacé par « Vider le cache » ou à la
// désinstallation.

Future<void>? _migration;

/// Dossier du cache d'images (créé si besoin). Au premier appel, les images
/// déjà en cache dans l'ancien dossier temporaire y sont déplacées.
Future<Directory> imageCacheDir() async {
  final base = await getApplicationSupportDirectory();
  final dir = Directory('${base.path}/batocera_img_cache');
  await (_migration ??= _migrate(dir));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<void> _migrate(Directory dir) async {
  try {
    final tmp = await getTemporaryDirectory();
    final old = Directory('${tmp.path}/batocera_img_cache');
    if (!await old.exists()) return;
    if (!await dir.exists()) await dir.create(recursive: true);
    await for (final e in old.list()) {
      if (e is! File) continue;
      final name = e.uri.pathSegments.last;
      final dest = File('${dir.path}/$name');
      if (await dest.exists()) continue;
      try {
        await e.rename(dest.path);
      } catch (_) {
        try {
          await e.copy(dest.path);
        } catch (_) {}
      }
    }
    await old.delete(recursive: true);
  } catch (_) {}
}
