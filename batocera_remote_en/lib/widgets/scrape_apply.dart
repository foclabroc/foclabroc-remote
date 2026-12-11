import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_state.dart';
import '../services/screenscraper_service.dart';
import '../theme/app_theme.dart';
import 'scrape_sheet.dart';

// Applying a ScreenScraper scrape, shared by the game page and the missing
// media list: same sequence as metadata editing (game closed, gamelist
// backup, pending, ES reloads).

/// Returns the written tags (media as absolute path) or null on failure.
Future<Map<String, String>?> applyScrapeChoice(
  BuildContext context, {
  required String system,
  required String romPath,
  required String gameName,
  required ScrapeChoice choice,
}) async {
  final state = context.read<AppState>();
  final messenger = ScaffoldMessenger.of(context);
  final mediaSvc = state.mediaService;
  final metaSvc = state.metadataService;

  // Logo tag: same rule as "Edit media" (wheel or marquee)
  String logoTag = 'marquee';
  if (choice.medias.any((m) => m.tag == 'marquee')) {
    final wheelExisting = await mediaSvc.findExistingMedia(system, romPath, 'wheel');
    final marqueeExisting = await mediaSvc.findExistingMedia(system, romPath, 'marquee');
    if (wheelExisting != null && marqueeExisting == null) {
      logoTag = 'wheel';
    } else if (wheelExisting == null && marqueeExisting == null) {
      logoTag = await mediaSvc.detectLogoTag(system);
    }
    if (!context.mounted) return null;
  }

  // Game running: ES rewrites the gamelist when the game exits
  final running = await metaSvc.isGameRunning();
  if (!context.mounted) return null;
  if (running) {
    final confirm = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Game running', style: TextStyle(fontSize: 15)),
        content: const Text('A game is running.\nTo save the scrape, it must be closed.\n\nContinue?', style: TextStyle(fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.accent),
            child: const Text('Close the game and save'),
          ),
        ],
      ),
    );
    if (confirm != true || !context.mounted) return null;
    await metaSvc.killRunningGame();
    if (!context.mounted) return null;
  }

  messenger.showSnackBar(SnackBar(
    content: Row(children: [
      const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
      const SizedBox(width: 12),
      Expanded(
        child: Text(choice.medias.isEmpty ? 'Saving…' : 'Downloading the media to Batocera (${choice.medias.length})…',
            style: const TextStyle(color: Colors.white)),
      ),
    ]),
    backgroundColor: AppColors.surface,
    behavior: SnackBarBehavior.floating,
    duration: const Duration(minutes: 3),
  ));

  final backupOk = await metaSvc.backupGamelist(system);
  final pendingFiles = await state.pendingService.listPendingFiles();
  if (running || pendingFiles.isNotEmpty) {
    await metaSvc.reloadEsGamelist();
    await Future.delayed(const Duration(seconds: 1));
  }
  if (pendingFiles.isNotEmpty) {
    try {
      await state.pendingService.applyPendingNoReload();
    } catch (_) {}
  }

  // Direct download on Batocera, at the same place as the media already there
  final medias = [
    for (final m in choice.medias) m.tag == 'marquee' && logoTag == 'wheel' ? m.asTag('wheel') : m,
  ];
  Map<String, String?> paths = {};
  try {
    paths = await ScreenScraperService(state.ssh).downloadMedias(system, romPath, medias);
  } catch (_) {
    paths = {for (final m in medias) m.tag: null};
  }
  final failures = paths.entries.where((e) => e.value == null).map((e) => e.key).toList();
  final tags = <String, String>{
    if (choice.writeText) ...choice.result.textTags,
    for (final e in paths.entries)
      if (e.value != null) e.key: e.value!,
  };

  var ok = false;
  if (tags.isNotEmpty) {
    await metaSvc.reloadEsGamelist();
    await Future.delayed(const Duration(seconds: 1));
    ok = await metaSvc.writeMetadata(system, romPath, gameName, tags);
    if (ok) await metaSvc.reloadEsGamelist();
  }

  final got = paths.values.where((v) => v != null).length;
  final msg = !ok
      ? 'Failed to save the scrape'
      : [
          if (choice.writeText) 'Texts updated',
          if (got > 0) '$got media${got > 1 ? 's' : ''}',
          if (failures.isNotEmpty) '${failures.length} failed',
          if (backupOk) 'backup created',
        ].join(' · ');
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    content: Row(children: [
      Icon(ok && failures.isEmpty ? Icons.check_circle_rounded : Icons.error_rounded,
          color: ok && failures.isEmpty ? AppColors.success : AppColors.warning, size: 18),
      const SizedBox(width: 10),
      Expanded(child: Text(msg, style: const TextStyle(color: Colors.white))),
    ]),
    backgroundColor: AppColors.surface,
    behavior: SnackBarBehavior.floating,
    duration: const Duration(seconds: 4),
  ));
  if (!ok) return null;
  // media: absolute path (read directly through SFTP)
  return {
    for (final e in tags.entries)
      e.key: e.value.startsWith('./') ? '/userdata/roms/$system/${e.value.substring(2)}' : e.value,
  };
}
