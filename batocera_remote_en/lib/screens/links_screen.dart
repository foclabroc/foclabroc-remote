import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'home_screen.dart';
import '../theme/app_theme.dart';
import '../widgets/ui_kit.dart';

class LinksScreen extends StatelessWidget {
  const LinksScreen({super.key});

  Future<void> _open(String url) async {
    final uri = Uri.parse(url);
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      await launchUrl(uri, mode: LaunchMode.platformDefault);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TabHeader(title: 'Useful links'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: [
                  // App update
                  UiCard(
                    tint: AppColors.accent,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        const IconTile(Icons.system_update_rounded, Colors.white,
                            background: AppColors.accent, size: 46, radius: 14, iconSize: 24),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Text('Foclabroc Remote',
                                style: TextStyle(color: AppColors.text, fontSize: 15, fontWeight: FontWeight.w700)),
                            Text('Version ${kAppVersion.split('-').first}',
                                style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                          ]),
                        ),
                      ]),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 40,
                        child: OutlinedButton.icon(
                          onPressed: () => _open('https://github.com/foclabroc/foclabroc-remote/releases'),
                          icon: const Icon(Icons.open_in_new_rounded, size: 17),
                          label: const Text('See releases on GitHub'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.text,
                            side: const BorderSide(color: AppColors.borderStrong),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ),
                    ]),
                  ),

                  const SectionLabel('Batocera', icon: Icons.menu_book_rounded),
                  GroupCard(children: [
                    _tile(icon: Icons.menu_book_rounded, color: UiColors.info,
                        title: 'Wiki Batocera',
                        subtitle: 'Official Batocera documentation',
                        url: 'https://wiki.batocera.org/'),
                    _tile(icon: Icons.forum_rounded, color: const Color(0xFF5865F2),
                        title: 'Official Batocera Discord',
                        subtitle: 'Official Batocera Discord server',
                        url: 'https://discord.gg/MZX8pMa6'),
                  ]),

                  const SectionLabel('French community', icon: Icons.groups_rounded),
                  GroupCard(children: [
                    _tile(icon: Icons.groups_rounded, color: const Color(0xFF1877F2),
                        title: 'Batocera Fans FR',
                        subtitle: 'French-speaking Facebook group',
                        url: 'https://www.facebook.com/groups/BatoceraFansFr/'),
                    _tile(icon: Icons.chat_rounded, color: const Color(0xFF5865F2),
                        title: 'Discord Batocera Fans FR',
                        subtitle: 'French community Discord server',
                        url: 'https://discord.gg/vY4rGeSP'),
                  ]),

                  const SectionLabel('Foclabroc', icon: Icons.person_rounded),
                  GroupCard(children: [
                    _tile(icon: Icons.smart_display_rounded, color: const Color(0xFFFF0000),
                        title: 'YouTube @foclabroc59',
                        subtitle: 'Tutorials and videos',
                        url: 'https://www.youtube.com/@foclabroc59'),
                    _tile(icon: Icons.code_rounded, color: AppColors.textSecondary,
                        title: 'GitHub foclabroc',
                        subtitle: 'batocera-switch, toolbox…',
                        url: 'https://github.com/foclabroc'),
                  ]),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile({
    required IconData icon, required Color color,
    required String title, required String subtitle, required String url,
  }) {
    return RowTile(
      icon: icon,
      color: color,
      iconSize: 40,
      title: title,
      subtitle: subtitle,
      onTap: () => _open(url),
      trailing: const Icon(Icons.open_in_new_rounded, color: AppColors.textMuted, size: 18),
    );
  }
}
