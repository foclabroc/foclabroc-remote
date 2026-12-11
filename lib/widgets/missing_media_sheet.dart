import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_state.dart';
import '../theme/app_theme.dart';
import 'scrape_apply.dart';
import 'scrape_sheet.dart';
import 'ui_kit.dart';

// Médias manquants d'un système : jeux sans jaquette, image, logo ou vidéo,
// à scraper un par un avec ScreenScraper.

const _kinds = <(String, String, IconData)>[
  ('thumbnail', 'Jaquette', Icons.photo_album_rounded),
  ('image', 'Image', Icons.image_rounded),
  ('logo', 'Logo', Icons.title_rounded),
  ('video', 'Vidéo', Icons.movie_rounded),
];

bool _has(Map<String, dynamic> g, String kind) {
  String v(String k) => (g[k] ?? '').toString().trim();
  if (kind == 'logo') return v('marquee').isNotEmpty || v('wheel').isNotEmpty;
  return v(kind).isNotEmpty;
}

/// Ouvre la liste des médias manquants. [games] est modifiée sur place après
/// chaque scrap (la liste des jeux du système se met donc à jour aussi).
Future<void> showMissingMedia(
  BuildContext context, {
  required String system,
  required String fullname,
  required List<Map<String, dynamic>> games,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (_) => _MissingMediaSheet(system: system, fullname: fullname, games: games),
  );
}

class _MissingMediaSheet extends StatefulWidget {
  final String system;
  final String fullname;
  final List<Map<String, dynamic>> games;
  const _MissingMediaSheet({required this.system, required this.fullname, required this.games});

  @override
  State<_MissingMediaSheet> createState() => _MissingMediaSheetState();
}

class _MissingMediaSheetState extends State<_MissingMediaSheet> {
  String _kind = 'thumbnail';
  final _busy = <String>{};

  int _count(String kind) => widget.games.where((g) => !_has(g, kind)).length;

  Future<void> _scrape(Map<String, dynamic> g) async {
    final path = (g['path'] ?? '').toString();
    final name = (g['name'] ?? '').toString();
    if (path.isEmpty) return;
    final ssh = context.read<AppState>().ssh;
    final choice = await showScrapeSheet(context,
        ssh: ssh, system: widget.system, romPath: path, gameName: name.isNotEmpty ? name : path.split('/').last);
    if (choice == null || !mounted) return;
    setState(() => _busy.add(path));
    final written = await applyScrapeChoice(context,
        system: widget.system, romPath: path, gameName: name, choice: choice);
    if (!mounted) return;
    setState(() {
      _busy.remove(path);
      if (written != null) g.addAll(written);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewPadding.bottom;
    final missing = widget.games.where((g) => !_has(g, _kind)).toList()
      ..sort((a, b) => (a['name'] ?? '').toString().toLowerCase().compareTo((b['name'] ?? '').toString().toLowerCase()));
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
            Icon(Icons.image_search_rounded, color: AppColors.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Médias manquants',
                    style: TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
                Text(widget.fullname,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
              ]),
            ),
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.textMuted),
            ),
          ]),
        ),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            children: [
              for (final (k, label, icon) in _kinds)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    selected: _kind == k,
                    onSelected: (_) => setState(() => _kind = k),
                    avatar: Icon(icon, size: 16, color: _kind == k ? Colors.white : AppColors.textSecondary),
                    label: Text('$label (${_count(k)})'),
                    showCheckmark: false,
                    selectedColor: AppColors.accent,
                    labelStyle: TextStyle(
                        color: _kind == k ? Colors.white : AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                        fontSize: 12.5),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: missing.isEmpty
              ? ListView(controller: scroll, children: const [
                  Padding(
                    padding: EdgeInsets.all(32),
                    child: Column(children: [
                      Icon(Icons.check_circle_rounded, color: AppColors.success, size: 42),
                      SizedBox(height: 10),
                      Text('Rien ne manque pour ce média.',
                          textAlign: TextAlign.center, style: TextStyle(color: AppColors.textSecondary)),
                    ]),
                  ),
                ])
              : ListView.builder(
                  controller: scroll,
                  padding: EdgeInsets.fromLTRB(14, 4, 14, 24 + bottom),
                  itemCount: missing.length + 1,
                  itemBuilder: (ctx, i) {
                    if (i == 0) {
                      return const Padding(
                        padding: EdgeInsets.fromLTRB(4, 0, 4, 8),
                        child: Text(
                          'Touche un jeu pour le scraper avec ScreenScraper : tu choisis le résultat et les médias.',
                          style: TextStyle(color: AppColors.textMuted, fontSize: 11.5, height: 1.3),
                        ),
                      );
                    }
                    final g = missing[i - 1];
                    final path = (g['path'] ?? '').toString();
                    final busy = _busy.contains(path);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: UiCard(
                        padding: EdgeInsets.zero,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: busy ? null : () => _scrape(g),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                            child: Row(children: [
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text((g['name'] ?? path.split('/').last).toString(),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w600)),
                                  const SizedBox(height: 5),
                                  Row(children: [
                                    for (final (k, _, icon) in _kinds)
                                      Padding(
                                        padding: const EdgeInsets.only(right: 8),
                                        child: Icon(icon,
                                            size: 16,
                                            color: _has(g, k)
                                                ? AppColors.success
                                                : AppColors.textMuted.withValues(alpha: 0.45)),
                                      ),
                                  ]),
                                ]),
                              ),
                              busy
                                  ? const SizedBox(
                                      width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                                  : Icon(Icons.travel_explore_rounded, color: AppColors.accent),
                            ]),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
