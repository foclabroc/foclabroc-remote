import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_theme.dart';
import 'ui_kit.dart';

/// "What's new" message shown at startup until the user
/// ticks "Don't show again" (stored per version: a new list
/// of changes will show again).
class WhatsNewDialog extends StatefulWidget {
  const WhatsNewDialog({super.key});

  /// Change it with every new list of changes.
  static const version = '3.56';
  static const _prefKey = 'whats_new_hidden_version';

  /// Shows the message unless the user hid it for this version.
  static Future<void> maybeShow(BuildContext context) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_prefKey) == version) return;
      if (!context.mounted) return;
      final hide = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (_) => const WhatsNewDialog(),
      );
      if (hide == true) await prefs.setString(_prefKey, version);
    } catch (_) {}
  }

  @override
  State<WhatsNewDialog> createState() => _WhatsNewDialogState();
}

class _WhatsNewDialogState extends State<WhatsNewDialog> {
  bool _hide = false;

  static final _items = <(IconData, Color, String, String)>[
    (Icons.travel_explore_rounded, Colors.lightGreenAccent, 'ScreenScraper scraping',
        'Game page → Scrape: results on the phone, pick the game and media, saved the way Batocera does.'),
    (Icons.settings_suggest_rounded, Colors.cyanAccent, 'System options',
        'A system\'s game list → ⚙ button: emulator, core and settings for all its games, like in Batocera.'),
    (Icons.tune_rounded, Colors.cyanAccent, 'Advanced game options',
        'Game page → Advanced options: emulator, core and settings for this game only, like in Batocera.'),
    (Icons.radar_rounded, AppColors.success, 'Find your Batocera',
        'Connection → Search: the app finds the Batocera machines on your Wi-Fi by itself, no address to type.'),
    (Icons.color_lens_rounded, UiColors.purple, 'Accent color',
        'Settings → Accent color: 8 colors to choose from for the whole app.'),
    (Icons.tune_rounded, UiColors.info, 'New Settings tab',
        'Menu → Settings: turn the ambient background, colored outline, swiping between games and animated loading on or off. Media caching and the cache are there too.'),
    (Icons.swipe_rounded, UiColors.purple, 'Next / previous game',
        'On a game page, swipe left or right (or tap the small arrows) to move to the next game of the list.'),
    (Icons.bolt_rounded, AppColors.warning, 'Fast transfers',
        'Images, manuals and files much faster; videos stream right away, no waiting for the download.'),
    (Icons.download_for_offline_rounded, UiColors.info, 'Media caching',
        'Settings → Cache all media: rebuilt, much faster, compressed or original, keeps going in the background.'),
    (Icons.keyboard_rounded, AppColors.accent, 'Search while typing',
        'Results finally show while the keyboard is open.'),
    (Icons.search_rounded, AppColors.success, 'Instant search',
        'Results from the first letter, ignoring accents and case, with matched letters highlighted.'),
    (Icons.blur_on_rounded, UiColors.purple, 'Ambient background',
        'Running game and game page: the game image blurred in the background. New "View game page" button in Running game.'),
    (Icons.dns_rounded, AppColors.accent, 'Several Batocera machines',
        'Data kept per machine (cache, library, history, pinned games). Offline, tap the "machine" chip to choose which one to show.'),
    (Icons.auto_awesome_rounded, AppColors.warning, 'Retro recap',
        'History → ✨ icon: your play time, number 1 game, favourite systems and genres, records… to share as an image.'),
    (Icons.insights_rounded, UiColors.purple, 'History: rankings',
        'Tap "Play time" to rank your games, "Top" to rank systems by play time.'),
    (Icons.emoji_events_rounded, AppColors.warning, 'Achievements',
        'Hide the unlocked ones (eye icon), tap one to open its RetroAchievements page.'),
    (Icons.apps_rounded, AppColors.accent, '"All games" tile',
        'At the top of the Library: the real total (no collections or duplicates) and the full list in one tap.'),
    (Icons.auto_awesome_rounded, AppColors.accent, 'New look',
        'Every tab redesigned: headers, cards and coloured tiles, button selectors.'),
    (Icons.cloud_off_rounded, AppColors.warning, 'Offline library',
        'Browsable without a connection (info, stats, search), refreshed on every connection.'),
    (Icons.photo_library_rounded, UiColors.info, 'Screenshot gallery',
        'Capture tab: preview, full screen, share, delete, and access to the video folder.'),
    (Icons.filter_list_rounded, AppColors.success, 'Handier library',
        'Favorites / Achievements / Collections filters, search without duplicates, clearer game counts.'),
    (Icons.push_pin_rounded, UiColors.cyan, 'Pinned games',
        'The game already running is marked "Running" and is no longer relaunched.'),
  ];

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: AppColors.borderStrong),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
            child: Row(children: [
              IconTile(Icons.celebration_rounded, Colors.white, background: AppColors.accent, size: 42, radius: 13),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('What\'s new?',
                      style: TextStyle(color: AppColors.text, fontSize: 19, fontWeight: FontWeight.w800)),
                  Text('Foclabroc Remote ${WhatsNewDialog.version}',
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                ]),
              ),
            ]),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              children: [
                for (final it in _items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      IconTile(it.$1, it.$2, size: 34, radius: 10, iconSize: 18),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(it.$3, style: const TextStyle(color: AppColors.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text(it.$4, style: const TextStyle(color: AppColors.textSecondary, fontSize: 12, height: 1.35)),
                        ]),
                      ),
                    ]),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppColors.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 16, 14),
            child: Row(children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => setState(() => _hide = !_hide),
                  child: Row(children: [
                    Checkbox(
                      value: _hide,
                      onChanged: (v) => setState(() => _hide = v ?? false),
                      activeColor: AppColors.accent,
                      visualDensity: VisualDensity.compact,
                    ),
                    const Flexible(
                      child: Text('Don\'t show again',
                          style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                    ),
                  ]),
                ),
              ),
              ElevatedButton(
                onPressed: () => Navigator.of(context, rootNavigator: true).pop(_hide),
                child: const Text('OK'),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}
