import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_state.dart';
import '../services/screenscraper_service.dart';
import '../theme/app_theme.dart';
import 'scrape_sheet.dart';

// Application d'un scrap ScreenScraper, commune à la fiche d'un jeu et à la liste
// des médias manquants : même enchaînement que l'édition des métadonnées (jeu
// fermé, sauvegarde du gamelist, pending, rechargements d'ES).

/// Renvoie les balises écrites (médias en chemin absolu) ou null en cas d'échec.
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

  // Balise du logo : même règle que « Éditer médias » (wheel ou marquee)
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

  // Jeu en cours : ES réécrit le gamelist à la sortie du jeu
  final running = await metaSvc.isGameRunning();
  if (!context.mounted) return null;
  if (running) {
    final confirm = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Jeu en cours', style: TextStyle(fontSize: 15)),
        content: const Text('Un jeu est en cours.\nPour enregistrer le scrap, il faut le fermer.\n\nContinuer ?', style: TextStyle(fontSize: 13)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Annuler')),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.accent),
            child: const Text('Fermer le jeu et enregistrer'),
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
        child: Text(choice.medias.isEmpty ? 'Enregistrement…' : 'Téléchargement des médias sur la Batocera (${choice.medias.length})…',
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

  // Téléchargement direct sur la Batocera, au même endroit que les médias déjà présents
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
      ? 'Échec de l\'enregistrement du scrap'
      : [
          if (choice.writeText) 'Textes mis à jour',
          if (got > 0) '$got média${got > 1 ? 's' : ''}',
          if (failures.isNotEmpty) '${failures.length} en échec',
          if (backupOk) 'backup créé',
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
  // médias : chemin absolu (lu directement en SFTP)
  return {
    for (final e in tags.entries)
      e.key: e.value.startsWith('./') ? '/userdata/roms/$system/${e.value.substring(2)}' : e.value,
  };
}
