import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../services/machine_store.dart';

// Image cache (boxart, screenshots, logos): in the app's internal storage,
// stored per Batocera machine (see MachineStore). Android doesn't clear it on
// its own; erased by "Clear cache" or on uninstall.

Future<void>? _migration;

/// Image cache folder of the active machine (created if needed).
Future<Directory> imageCacheDir() async {
  await MachineStore.init();
  if (MachineStore.activeId.isEmpty) await (_migration ??= _migrateTmp());
  return MachineStore.dir('img_cache');
}

/// Before the first identified machine: the old cache from the temp
/// folder (before v3.34) moves to internal storage.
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
