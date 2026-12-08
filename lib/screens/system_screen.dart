import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/quick_access.dart';
import '../widgets/ui_kit.dart';

class SystemScreen extends StatelessWidget {
  const SystemScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TabHeader(title: 'Système', subtitle: 'Contrôle de Batocera'),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Volume ──────────────────────────────────────────
                    UiCard(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                      child: Column(children: [
                        Row(children: [
                          IconTile(
                            state.volume == 0
                                ? Icons.volume_off_rounded
                                : state.volume < 50
                                    ? Icons.volume_down_rounded
                                    : Icons.volume_up_rounded,
                            UiColors.info,
                            size: 38, radius: 12, iconSize: 20,
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Text('Volume', style: TextStyle(color: AppColors.text, fontSize: 14.5, fontWeight: FontWeight.w700)),
                          ),
                          Text('${state.volume} %',
                              style: const TextStyle(color: AppColors.text, fontSize: 18, fontWeight: FontWeight.w800)),
                        ]),
                        SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 8,
                            activeTrackColor: UiColors.info,
                            inactiveTrackColor: Colors.white.withValues(alpha: 0.08),
                            thumbColor: Colors.white,
                            overlayColor: UiColors.info.withValues(alpha: 0.15),
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 11),
                          ),
                          child: Slider(
                            value: state.volume.toDouble(),
                            min: 0, max: 100, divisions: 20,
                            onChanged: (v) => state.setVolume(v.round()),
                          ),
                        ),
                      ]),
                    ),

                    // ── Alimentation ─────────────────────────
                    const SectionLabel('Alimentation', icon: Icons.bolt_rounded),
                    Row(children: [
                      Expanded(child: ActionTile(
                        compact: true,
                        icon: Icons.refresh_rounded,
                        label: 'Actualiser ES',
                        color: AppColors.success,
                        onTap: () => _confirmAction(context,
                          title: 'Actualiser la liste des jeux ?',
                          body: 'EmulationStation va redémarrer.',
                          onConfirm: () async => await state.ssh.execute('batocera-es-swissknife --restart'),
                        ),
                      )),
                      const SizedBox(width: 8),
                      Expanded(child: ActionTile(
                        compact: true,
                        icon: Icons.restart_alt_rounded,
                        label: 'Redémarrer',
                        color: AppColors.warning,
                        onTap: () => _confirmAction(context,
                          title: 'Redémarrer ?',
                          body: 'Batocera va redémarrer.',
                          dangerous: true,
                          onConfirm: () async {
                            await state.ssh.reboot();
                            if (context.mounted) await state.disconnect();
                          },
                        ),
                      )),
                      const SizedBox(width: 8),
                      Expanded(child: ActionTile(
                        compact: true,
                        icon: Icons.power_settings_new_rounded,
                        label: 'Éteindre',
                        color: AppColors.danger,
                        onTap: () => _confirmAction(context,
                          title: 'Éteindre ?',
                          body: "Batocera va s'arrêter.",
                          dangerous: true,
                          onConfirm: () async {
                            await state.ssh.execute('batocera-es-swissknife --shutdown');
                            if (context.mounted) await state.disconnect();
                          },
                        ),
                      )),
                    ]),

                    // ── Jeu en cours ──────────────────
                    const SectionLabel('Jeu en cours', icon: Icons.sports_esports_rounded),
                    Row(children: [
                      Expanded(child: _MiniAction(
                        icon: Icons.logout_rounded,
                        label: 'Quitter',
                        subtitle: 'Arrêt propre',
                        color: UiColors.info,
                        onTap: !state.gameRunning ? null : () => _confirmAction(context,
                          title: 'Quitter le jeu ?',
                          body: 'Le jeu va être quitté proprement.',
                          dangerous: false,
                          onConfirm: () async => await state.ssh.execute('hotkeygen --send exit'),
                        ),
                      )),
                      const SizedBox(width: 8),
                      Expanded(child: _MiniAction(
                        icon: Icons.dangerous_rounded,
                        label: 'Tuer',
                        subtitle: 'Force kill',
                        color: AppColors.danger,
                        onTap: !state.gameRunning ? null : () => _confirmAction(context,
                          title: 'Forcer l\'arrêt ?',
                          body: "L'émulateur va être tué.",
                          dangerous: true,
                          onConfirm: () async => await state.ssh.execute('curl http://127.0.0.1:1234/emukill'),
                        ),
                      )),
                    ]),

                    // ── Performance ─────────────────────────────────────
                    const SectionLabel('Performance', icon: Icons.speed_rounded),
                    _PowerModeSelector(ssh: state.ssh),

                    // ── Interface ───────────────────────────────────────
                    const SectionLabel('Interface', icon: Icons.palette_rounded),
                    EsThemeCard(ssh: state.ssh),

                    // ── Logs ────────────────────────────────────────────
                    const SectionLabel('Logs', icon: Icons.article_rounded),
                    GroupCard(children: [
                      _LogButton(
                        label: 'stderr',
                        icon: Icons.error_outline_rounded,
                        color: AppColors.warning,
                        filename: 'es_launch_stderr.log',
                        ssh: state.ssh,
                      ),
                      _LogButton(
                        label: 'stdout',
                        icon: Icons.description_rounded,
                        color: AppColors.success,
                        filename: 'es_launch_stdout.log',
                        ssh: state.ssh,
                      ),
                    ]),

                    // ── Application ─────────────────────────────────────
                    const SectionLabel('Application', icon: Icons.phone_android_rounded),
                    UiCard(
                      padding: const EdgeInsets.all(4),
                      child: RowTile(
                        icon: Icons.cleaning_services_rounded,
                        color: AppColors.textSecondary,
                        iconSize: 36,
                        title: 'Vider le cache',
                        subtitle: 'Images et vidéos mises en cache',
                        onTap: () => _confirmAction(context,
                          title: 'Vider le cache ?',
                          body: 'Les images et vidéos mises en cache seront supprimées. Elles seront re-téléchargées à la prochaine utilisation.',
                          dangerous: false,
                          onConfirm: () async {
                            try {
                              final dir = await getTemporaryDirectory();
                              final cacheFolder = Directory('${dir.path}/batocera_img_cache');
                              if (await cacheFolder.exists()) {
                                await cacheFolder.delete(recursive: true);
                              }
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                                  content: Text('Cache vidé !', style: TextStyle(color: Colors.white)),
                                  backgroundColor: AppColors.surface,
                                  behavior: SnackBarBehavior.floating,
                                ));
                              }
                            } catch (e) {
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                  content: Text('Erreur : $e', style: const TextStyle(color: Colors.white)),
                                  backgroundColor: AppColors.danger,
                                  behavior: SnackBarBehavior.floating,
                                ));
                              }
                            }
                          },
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmAction(
    BuildContext context, {
    required String title,
    required String body,
    required Future<void> Function() onConfirm,
    bool dangerous = false,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(false),
            child: const Text('Annuler'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx, rootNavigator: true).pop(true),
            style: dangerous ? ElevatedButton.styleFrom(backgroundColor: AppColors.danger) : null,
            child: const Text('Confirmer'),
          ),
        ],
      ),
    );
    if (confirmed == true) await onConfirm();
  }
}

// ─── Power Mode Selector ─────────────────────────────────────────────────────

class _PowerModeSelector extends StatefulWidget {
  final dynamic ssh;
  const _PowerModeSelector({required this.ssh});

  @override
  State<_PowerModeSelector> createState() => _PowerModeSelectorState();
}

class _PowerModeSelectorState extends State<_PowerModeSelector> {
  String _current = '';
  String _selectedMode = 'balanced';
  bool _loading = false;

  static const _modes = [
    ('highperformance', 'Performance'),
    ('balanced', 'Équilibré'),
    ('powersaver', 'Économie'),
  ];

  @override
  void initState() {
    super.initState();
    _loadGovernor();
  }

  Future<void> _loadGovernor() async {
    try {
      final g = await widget.ssh.readFile('/sys/devices/system/cpu/cpufreq/policy0/scaling_governor');
      if (mounted) {
        setState(() {
          _current = g.trim();
          // Mode affiché d'après le governor réel
          if (!_loading) {
            if (_current == 'performance') _selectedMode = 'highperformance';
            if (_current == 'powersave') _selectedMode = 'powersaver';
            if (_current == 'schedutil' || _current == 'ondemand') _selectedMode = 'balanced';
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _setMode(String mode) async {
    setState(() { _loading = true; _selectedMode = mode; });
    try {
      await widget.ssh.execute('batocera-power-mode $mode');
      await Future.delayed(const Duration(milliseconds: 800));
      await _loadGovernor();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentedPills<String>(
        options: [
          for (final m in _modes.reversed)
            (
              m.$1,
              m.$1 == 'highperformance' ? 'Perf.' : m.$2,
              m.$1 == 'powersaver' ? Icons.eco_rounded : m.$1 == 'highperformance' ? Icons.rocket_launch_rounded : null,
            ),
        ],
        selected: _selectedMode,
        onChanged: _loading ? null : _setMode,
      ),
      if (_current.isNotEmpty || _loading)
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
          child: Row(children: [
            Text('Governor : $_current', style: const TextStyle(color: AppColors.textMuted, fontSize: 11)),
            if (_loading) ...[
              const SizedBox(width: 8),
              const SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.5, color: AppColors.textMuted)),
            ],
          ]),
        ),
    ]);
  }
}

// ─── Log Button ───────────────────────────────────────────────────────────────

class _LogButton extends StatefulWidget {
  final String label;
  final String filename;
  final IconData icon;
  final Color color;
  final dynamic ssh;

  const _LogButton({
    required this.label, required this.filename,
    required this.icon, required this.color, required this.ssh,
  });

  @override
  State<_LogButton> createState() => _LogButtonState();
}

class _LogButtonState extends State<_LogButton> {
  bool _loading = false;

  Future<void> _showLog(BuildContext ctx) async {
    setState(() => _loading = true);
    String logContent;
    try {
      logContent = await widget.ssh.readLog(widget.filename);
    } catch (e) {
      logContent = 'Erreur : $e';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    if (!mounted) return;

    final capturedContent = logContent;
    final capturedFilename = widget.filename;
    if (!ctx.mounted) return;

    showModalBottomSheet(
      context: ctx,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetCtx) => DraggableScrollableSheet(
        initialChildSize: 0.75, maxChildSize: 0.95, minChildSize: 0.4,
        expand: false,
        builder: (_, scrollCtrl) => Column(
          children: [
            Container(
              margin: const EdgeInsets.symmetric(vertical: 10),
              width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 12),
              child: Row(
                children: [
                  Icon(widget.icon, color: widget.color, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(capturedFilename,
                      style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600))),
                  IconButton(
                    icon: const Icon(Icons.share_rounded, color: Colors.white54, size: 20),
                    onPressed: () => Share.share(capturedContent, subject: capturedFilename),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, color: Colors.white38, size: 20),
                    onPressed: () => Navigator.of(sheetCtx, rootNavigator: true).pop(),
                  ),
                ],
              ),
            ),
            const Divider(color: Colors.white10, height: 1),
            Expanded(child: SingleChildScrollView(
              controller: scrollCtrl,
              padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(sheetCtx).padding.bottom),
              child: SelectableText(capturedContent,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.white70, height: 1.6)),
            )),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return RowTile(
      icon: widget.icon,
      color: widget.color,
      iconSize: 34,
      dense: true,
      monoTitle: true,
      title: widget.filename,
      onTap: _loading ? null : () => _showLog(context),
      trailing: _loading
          ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.5, color: widget.color))
          : const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
    );
  }
}

class _MiniAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final String subtitle;
  final Color color;
  final VoidCallback? onTap;
  const _MiniAction({required this.icon, required this.label, required this.subtitle, required this.color, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onTap == null ? 0.4 : 1,
      child: UiCard(
      radius: 14,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      onTap: onTap,
      child: Row(children: [
        IconTile(icon, color, size: 30, radius: 10, iconSize: 17),
        const SizedBox(width: 8),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: AppColors.text, fontSize: 12.5, fontWeight: FontWeight.w700)),
            Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.textMuted, fontSize: 10)),
          ]),
        ),
      ]),
      ),
    );
  }
}
