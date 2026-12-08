import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../services/machine_store.dart';

// Cache des images (jaquettes, screenshots, logos) : dans le stockage interne
// de l'appli, rangé par machine Batocera (voir MachineStore). Android ne le
// vide pas tout seul ; effacé par « Vider le cache » ou à la désinstallation.

Future<void>? _migration;

/// Dossier du cache d'images de la machine active (créé si besoin).
Future<Directory> imageCacheDir() async {
  await MachineStore.init();
  if (MachineStore.activeId.isEmpty) await (_migration ??= _migrateTmp());
  return MachineStore.dir('img_cache');
}

/// Avant la première machine identifiée : l'ancien cache du dossier
/// temporaire (avant v3.34) rejoint le stockage interne.
Future<void> _migrateTmp() async {
  try {
    final tmp = await getTemporaryDirectory();
    final old = Directory('${tmp.path}/batocera_img_cache');
    if (!await old.exists()) return;
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/batocera_img_cache');
    if (!await dir.exists()) await dir.create(recursive: true);
    await for (final e in old.list()) {
      if (e is! File) continue;
      final dest = File('${dir.path}/${e.uri.pathSegments.last}');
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
