import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/ui_kit.dart';
import '../utils/image_cache_dir.dart';
import '../services/media_precache.dart';
import '../services/media_server.dart';
import '../services/background_keepalive.dart';
import '../services/ui_prefs.dart';
import '../widgets/scrape_sheet.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const TabHeader(title: 'Paramètres', subtitle: 'Affichage et application'),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Affichage ─────────────────────────────────────
                    const SectionLabel('Affichage', icon: Icons.palette_rounded),
                    GroupCard(children: [
                      ValueListenableBuilder<int>(
                        valueListenable: UiPrefs.accent,
                        builder: (context, argb, _) => Padding(
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: Color(argb).withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(Icons.color_lens_rounded, color: Color(argb), size: 20),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text('Couleur d\'accent',
                                      style: TextStyle(color: AppColors.text, fontSize: 14.5, fontWeight: FontWeight.w600)),
                                  SizedBox(height: 2),
                                  Text('Boutons, onglet actif, liens… dans toute l\'appli',
                                      style: TextStyle(color: AppColors.textMuted, fontSize: 12, height: 1.3)),
                                ]),
                              ),
                            ]),
                            const SizedBox(height: 12),
                            Wrap(spacing: 10, runSpacing: 10, children: [
                              for (final c in UiPrefs.accents)
                                GestureDetector(
                                  onTap: () => UiPrefs.setAccent(c),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 200),
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: Color(c),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                          color: c == argb ? Colors.white : Colors.transparent, width: 2.5),
                                      boxShadow: c == argb
                                          ? [BoxShadow(color: Color(c).withValues(alpha: 0.55), blurRadius: 10)]
                                          : null,
                                    ),
                                    child: c == argb
                                        ? const Icon(Icons.check_rounded, color: Colors.white, size: 18)
                                        : null,
                                  ),
                                ),
                            ]),
                          ]),
                        ),
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: UiPrefs.ambient,
                        builder: (context, on, _) => _OptionSwitch(
                          icon: Icons.blur_on_rounded,
                          color: UiColors.purple,
                          title: 'Fond ambiance',
                          subtitle: 'Image du jeu floutée derrière la fiche d\'un jeu et Jeu en cours',
                          value: on,
                          onChanged: (v) => UiPrefs.set(UiPrefs.ambient, v),
                        ),
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: UiPrefs.glow,
                        builder: (context, on, _) => _OptionSwitch(
                          icon: Icons.light_mode_rounded,
                          color: AppColors.warning,
                          title: 'Contour aux couleurs du jeu',
                          subtitle: 'Halo lumineux autour du jeu dans Jeu en cours',
                          value: on,
                          onChanged: (v) => UiPrefs.set(UiPrefs.glow, v),
                        ),
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: UiPrefs.swipe,
                        builder: (context, on, _) => _OptionSwitch(
                          icon: Icons.swipe_rounded,
                          color: UiColors.info,
                          title: 'Balayer pour changer de jeu',
                          subtitle: 'Gauche / droite sur la fiche = jeu suivant / précédent de la liste',
                          value: on,
                          onChanged: (v) => UiPrefs.set(UiPrefs.swipe, v),
                        ),
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable: UiPrefs.animatedLoading,
                        builder: (context, on, _) => _OptionSwitch(
                          icon: Icons.auto_awesome_rounded,
                          color: AppColors.success,
                          title: 'Chargements animés',
                          subtitle: 'Reflet lumineux sur les formes grises pendant les chargements',
                          value: on,
                          onChanged: (v) => UiPrefs.set(UiPrefs.animatedLoading, v),
                        ),
                      ),
                      ValueListenableBuilder<double>(
                        valueListenable: UiPrefs.descSize,
                        builder: (context, size, _) => Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: AppColors.accent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(Icons.format_size_rounded, color: AppColors.accent, size: 20),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text('Taille du texte',
                                      style: TextStyle(color: AppColors.text, fontSize: 14.5, fontWeight: FontWeight.w600)),
                                  SizedBox(height: 2),
                                  Text('Description et infos (genre, année, temps de jeu…) sur la fiche d\'un jeu',
                                      style: TextStyle(color: AppColors.textMuted, fontSize: 12, height: 1.3)),
                                ]),
                              ),
                            ]),
                            const SizedBox(height: 10),
                            SegmentedPills<double>(
                              options: const [(12.0, 'Normal', null), (14.0, 'Grand', null), (16.0, 'Très grand', null), (18.0, 'Énorme', null)],
                              selected: size,
                              onChanged: UiPrefs.setDescSize,
                            ),
                            const SizedBox(height: 10),
                            Row(children: [
                              Icon(Icons.category_rounded, size: size, color: size > 12 ? Colors.white60 : Colors.white38),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text('Arcade / Course · 1985 · Joué 48 fois',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: size > 12 ? Colors.white60 : Colors.white38, fontSize: size - 1)),
                              ),
                            ]),
                            const SizedBox(height: 6),
                            Text('Aperçu : vous incarnez un chevalier qui doit récupérer d\'étranges objets venus d\'un autre temps.',
                                style: TextStyle(
                                    color: size > 12 ? Colors.white70 : Colors.white60, fontSize: size, height: 1.6)),
                          ]),
                        ),
                      ),
                    ]),

                    // ── Scraper ─────────────────────────────────────────
                    const SectionLabel('Scraper', icon: Icons.travel_explore_rounded),
                    GroupCard(children: [
                      RowTile(
                        icon: Icons.key_rounded,
                        color: AppColors.success,
                        iconSize: 36,
                        dense: true,
                        title: 'Identifiants ScreenScraper',
                        subtitle: 'Identifiant développeur pour « Scraper » depuis la fiche d\'un jeu',
                        trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
                        onTap: () => showScreenScraperCredentials(context),
                      ),
                      RowTile(
                        icon: Icons.speed_rounded,
                        color: AppColors.success,
                        iconSize: 36,
                        dense: true,
                        title: 'Mon quota ScreenScraper',
                        subtitle: 'Requêtes utilisées aujourd\'hui avec ton compte',
                        trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
                        onTap: state.isConnected ? () => showScreenScraperQuota(context, state.ssh) : null,
                      ),
                    ]),

                    // ── Application ─────────────────────────────────────
                    const SectionLabel('Application', icon: Icons.phone_android_rounded),
                    GroupCard(children: [
                      ValueListenableBuilder<bool>(
                        valueListenable: UiPrefs.backgroundConnection,
                        builder: (context, on, _) => _OptionSwitch(
                          icon: Icons.link_rounded,
                          color: AppColors.success,
                          title: 'Rester connecté en arrière-plan',
                          subtitle: 'Garde la connexion SSH quand l\'appli est en arrière-plan (notification « Connecté à Batocera »)',
                          value: on,
                          onChanged: (v) => UiPrefs.set(UiPrefs.backgroundConnection, v),
                        ),
                      ),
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
  }}

// Ligne d'option avec interrupteur (icône, titre, explication)
class _OptionSwitch extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _OptionSwitch({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(color: AppColors.text, fontSize: 14.5, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(subtitle, style: const TextStyle(color: AppColors.textMuted, fontSize: 12, height: 1.3)),
            ]),
          ),
          const SizedBox(width: 8),
          Switch(value: value, onChanged: onChanged, activeThumbColor: color),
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
