import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/quick_access.dart';
import '../widgets/ui_kit.dart';
import '../utils/image_cache_dir.dart';
import '../services/media_precache.dart';
import '../services/media_server.dart';
import '../services/background_keepalive.dart';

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
                    GroupCard(children: [
                      ValueListenableBuilder<bool>(
                        valueListenable: MediaServer.instance.active,
                        builder: (context, on, _) => RowTile(
                          icon: Icons.bolt_rounded,
                          color: on ? AppColors.success : AppColors.textMuted,
                          iconSize: 36,
                          title: 'Transferts rapides',
                          subtitle: on ? 'Actif · serveur temporaire (port ${MediaServer.instance.port})' : 'Inactif · transferts via SSH (touche pour relancer)',
                          trailing: StatusPill(label: on ? 'ON' : 'SSH', color: on ? AppColors.success : AppColors.textMuted),
                          onTap: !state.isConnected || on
                              ? null
                              : () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  messenger.showSnackBar(const SnackBar(
                                    content: Text('Relance du serveur…', style: TextStyle(color: Colors.white)),
                                    backgroundColor: AppColors.surface,
                                    behavior: SnackBarBehavior.floating,
                                    duration: Duration(seconds: 2),
                                  ));
                                  final ok = await MediaServer.instance.start(state.ssh);
                                  messenger.showSnackBar(SnackBar(
                                    content: Text(ok ? 'Serveur temporaire actif ✓' : 'Serveur injoignable depuis le téléphone : transferts via SSH',
                                        style: const TextStyle(color: Colors.white)),
                                    backgroundColor: ok ? AppColors.surface : AppColors.danger,
                                    behavior: SnackBarBehavior.floating,
                                  ));
                                },
                        ),
                      ),
                      RowTile(
                        icon: Icons.download_for_offline_rounded,
                        color: UiColors.info,
                        iconSize: 36,
                        title: 'Mettre en cache tous les médias',
                        subtitle: 'Screenshots, boîtiers et logos pour le hors ligne',
                        onTap: state.isConnected ? () => _precacheMedia(context, state) : null,
                      ),
                      RowTile(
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
                              final cacheFolder = await imageCacheDir();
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
                    ]),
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

// ═══ Mise en cache de tous les médias (hors ligne) ═══

String _fmtBytes(int b) {
  if (b >= 1024 * 1024 * 1024) return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} Go';
  if (b >= 1024 * 1024) return '${(b / (1024 * 1024)).toStringAsFixed(0)} Mo';
  if (b >= 1024) return '${(b / 1024).toStringAsFixed(0)} Ko';
  return '$b o';
}

Future<void> _precacheMedia(BuildContext context, AppState state) async {
  final pre = MediaPrecache(state.ssh);
  // 1) Avertissement + calcul du poids, puis Oui / Non
  final measureF = pre.measure();
  final localF = MediaPrecache.localCacheSize();
  // Choix de la qualité : compressé (équilibré) ou original
  var squeeze = true;
  final ok = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
      title: const Text('Mettre en cache tous les médias ?'),
      content: FutureBuilder<List<Object?>>(
        future: Future.wait<Object?>([measureF, localF]),
        builder: (_, snap) {
          final warn = Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.warning.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
            ),
            child: const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.warning_amber_rounded, color: AppColors.warning, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Selon la taille de ta bibliothèque, ça peut prendre beaucoup de place sur le téléphone et durer un moment.',
                  style: TextStyle(color: AppColors.warning, fontSize: 12.5, height: 1.35)),
              ),
            ]),
          );
          const intro = Text(
            'Screenshots, boîtiers et logos de toute la bibliothèque (sans les collections) seront téléchargés pour rester visibles hors ligne. Les vidéos, maps et manuels ne sont pas concernés.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.4));
          Widget body;
          if (snap.connectionState != ConnectionState.done) {
            body = const Row(children: [
              SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 10),
              Text('Calcul du poids des médias…', style: TextStyle(color: AppColors.textSecondary)),
            ]);
          } else {
            final m = snap.data?[0] as (int, int, int)?;
            final local = (snap.data?[1] as int?) ?? 0;
            body = m == null
                ? const Text('Impossible de calculer le poids (Batocera ne répond pas ?).',
                    style: TextStyle(color: AppColors.danger))
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('Poids actuel des médias de la bibliothèque :',
                        style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                    const SizedBox(height: 2),
                    Text('${m.$1} fichiers · déjà en cache sur le téléphone : ${_fmtBytes(local)}',
                        style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
                    const SizedBox(height: 10),
                    _QualityOption(
                      selected: squeeze,
                      title: 'Compressé (équilibré)',
                      subtitle: '1080 px max · JPEG · recommandé',
                      size: '≈ ${_fmtBytes(m.$3)}',
                      note: m.$3 < m.$2 ? 'soit environ ${(100 - m.$3 * 100 / (m.$2 == 0 ? 1 : m.$2)).round()} % de place en moins' : null,
                      onTap: () => setD(() => squeeze = true),
                    ),
                    const SizedBox(height: 8),
                    _QualityOption(
                      selected: !squeeze,
                      title: 'Original',
                      subtitle: 'Qualité d\'origine, aucun redimensionnement',
                      size: _fmtBytes(m.$2),
                      onTap: () => setD(() => squeeze = false),
                    ),
                    const SizedBox(height: 8),
                    Text('La compression ne concerne que cette mise en cache : en naviguant, les images restent en qualité d\'origine.',
                        style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5, height: 1.35)),
                  ]);
          }
          return SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              intro,
              const SizedBox(height: 12),
              warn,
              const SizedBox(height: 14),
              body,
            ]),
          );
        },
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Non')),
        FutureBuilder<(int, int, int)?>(
          future: measureF,
          builder: (_, snap) => ElevatedButton(
            onPressed: snap.connectionState == ConnectionState.done && snap.data != null
                ? () => Navigator.pop(ctx, true)
                : null,
            child: const Text('Oui'),
          ),
        ),
      ],
    )),
  );
  if (ok != true || !context.mounted) return;
  await MediaPrecache.setCompress(squeeze);
  if (!context.mounted) return;

  // 2) Téléchargement avec progression (annulable)
  final progress = ValueNotifier<PrecacheProgress>(const PrecacheProgress(0, 0, 0));
  final nav = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.of(context);
  var cancelled = false;
  showDialog<void>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Mise en cache des médias'),
        content: ValueListenableBuilder<PrecacheProgress>(
          valueListenable: progress,
          builder: (_, p, __) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: p.total > 0 ? p.done / p.total : null,
                minHeight: 8,
                color: AppColors.accent,
                backgroundColor: Colors.white.withValues(alpha: 0.08),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              p.total > 0
                  ? '${p.done} / ${p.total} · ${_fmtBytes(p.bytes)}'
                  : 'Préparation de la liste…',
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              pre.cancel();
            },
            child: const Text('Annuler'),
          ),
        ],
      ),
    ),
  );
  // Service au premier plan : le transfert continue si l'appli passe en arrière-plan
  await BackgroundKeepAlive.start(channelName: 'Transferts', title: 'Mise en cache des médias', text: 'Préparation…');
  int added = 0;
  try {
    added = await pre.run((p) {
      progress.value = p;
      if (p.total > 0) BackgroundKeepAlive.update('${p.done} / ${p.total} · ${_fmtBytes(p.bytes)}');
    }, compress: squeeze);
  } catch (_) {}
  await BackgroundKeepAlive.stop();
  if (nav.mounted) nav.pop();
  progress.dispose();
  messenger.showSnackBar(SnackBar(
    content: Text(
      pre.stalled
          ? 'Transfert interrompu ($added fichiers ajoutés). Vérifie la connexion puis relance : la mise en cache reprendra là où elle s\'est arrêtée.'
          : cancelled
          ? 'Mise en cache annulée ($added fichiers ajoutés)'
          : added == 0
              ? 'Tous les médias étaient déjà en cache'
              : '$added médias mis en cache ✓',
      style: const TextStyle(color: Colors.white)),
    backgroundColor: AppColors.surface,
    behavior: SnackBarBehavior.floating,
  ));
}

class _QualityOption extends StatelessWidget {
  final bool selected;
  final String title;
  final String subtitle;
  final String size;
  final String? note;
  final VoidCallback onTap;
  const _QualityOption({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.size,
    this.note,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = selected ? AppColors.accent : AppColors.border;
    return Material(
      color: selected ? AppColors.accent.withValues(alpha: 0.10) : Colors.white.withValues(alpha: 0.03),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: c)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
          child: Row(children: [
            Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                color: selected ? AppColors.accent : AppColors.textMuted, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(color: AppColors.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
                Text(subtitle, style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
                if (note != null)
                  Text(note!, style: const TextStyle(color: AppColors.success, fontSize: 11.5, fontWeight: FontWeight.w600)),
              ]),
            ),
            const SizedBox(width: 8),
            Text(size, style: const TextStyle(color: AppColors.text, fontSize: 15, fontWeight: FontWeight.w800)),
          ]),
        ),
      ),
    );
  }
}
