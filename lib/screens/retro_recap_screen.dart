import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../theme/app_theme.dart';
import '../widgets/ui_kit.dart';

/// « Bilan rétro » façon Wrapped : temps de jeu, jeux et systèmes préférés,
/// genres, records… calculé à partir des données de l'Historique
/// (lastplayed / playcount / gametime). Partageable en image.
class RetroRecapScreen extends StatefulWidget {
  final List<Map<String, dynamic>> games;
  final Map<String, Uint8List> logos;
  const RetroRecapScreen({super.key, required this.games, this.logos = const {}});

  @override
  State<RetroRecapScreen> createState() => _RetroRecapScreenState();
}

class _RetroRecapScreenState extends State<RetroRecapScreen> {
  // 0 = depuis toujours, 1 = cette année, 2 = 30 derniers jours (date de dernière partie)
  int _period = 0;
  final _shotKey = GlobalKey();
  bool _sharing = false;

  static DateTime? _parse(String? v) {
    if (v == null || v.length < 15) return null;
    try {
      return DateTime(
        int.parse(v.substring(0, 4)), int.parse(v.substring(4, 6)), int.parse(v.substring(6, 8)),
        int.parse(v.substring(9, 11)), int.parse(v.substring(11, 13)), int.parse(v.substring(13, 15)),
      );
    } catch (_) {
      return null;
    }
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _dur(int secs) {
    if (secs <= 0) return '0 min';
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    if (h == 0) return '$m min';
    return '$h h ${_two(m)}';
  }

  static int _time(Map<String, dynamic> g) => int.tryParse('${g['gametime'] ?? 0}') ?? 0;
  static int _count(Map<String, dynamic> g) => int.tryParse('${g['playcount'] ?? 0}') ?? 0;

  List<Map<String, dynamic>> get _games {
    final now = DateTime.now();
    return widget.games.where((g) {
      if (_period == 0) return true;
      final d = _parse(g['lastplayed']?.toString());
      if (d == null) return false;
      if (_period == 1) return d.year == now.year;
      return now.difference(d).inDays <= 30;
    }).toList();
  }

  Future<void> _share() async {
    if (_sharing) return;
    setState(() => _sharing = true);
    try {
      final boundary = _shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2.5);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/bilan_retro.png');
      await f.writeAsBytes(data!.buffer.asUint8List());
      await Share.shareXFiles([XFile(f.path)], text: 'Mon bilan rétro · Foclabroc Remote');
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Erreur : $e')));
      }
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final games = _games;
    final totalTime = games.fold<int>(0, (s, g) => s + _time(g));
    final totalCount = games.fold<int>(0, (s, g) => s + _count(g));

    // Par système : temps, nombre de jeux, nom complet
    final perSys = <String, (int, int, String)>{};
    for (final g in games) {
      final k = '${g['_systemName']}';
      final c = perSys[k];
      perSys[k] = ((c?.$1 ?? 0) + _time(g), (c?.$2 ?? 0) + 1, '${g['_systemFullname'] ?? k}');
    }
    final systems = perSys.entries.toList()..sort((a, b) => b.value.$1.compareTo(a.value.$1));

    // Par genre (premier genre si plusieurs)
    final perGenre = <String, int>{};
    for (final g in games) {
      final raw = '${g['genre'] ?? ''}'.trim();
      if (raw.isEmpty) continue;
      final genre = raw.split(RegExp(r'[,/;]')).first.trim();
      if (genre.isEmpty) continue;
      perGenre[genre] = (perGenre[genre] ?? 0) + _time(g);
    }
    final genres = perGenre.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));

    final byTime = [...games.where((g) => _time(g) > 0)]..sort((a, b) => _time(b).compareTo(_time(a)));
    final byCount = [...games.where((g) => _count(g) > 0)]..sort((a, b) => _count(b).compareTo(_count(a)));
    final marathon = [...games.where((g) => _count(g) > 0 && _time(g) > 0)]
      ..sort((a, b) => (_time(b) / _count(b)).compareTo(_time(a) / _count(a)));
    final once = games.where((g) => _count(g) == 1).length;
    final top = byTime.isNotEmpty ? byTime.first : null;

    final now = DateTime.now();
    final periodLabel = _period == 0
        ? 'Depuis toujours'
        : _period == 1
            ? '${now.year}'
            : '30 derniers jours';

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // Décalé à droite du bouton menu (posé par HomeScreen)
          Padding(
            padding: const EdgeInsets.fromLTRB(64, 10, 16, 8),
            child: Row(children: [
              HeaderIconButton(icon: Icons.arrow_back_rounded, onTap: () => Navigator.of(context).pop()),
              const SizedBox(width: 12),
              const Expanded(
                child: Text('Bilan rétro',
                    style: TextStyle(color: AppColors.text, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.3)),
              ),
              HeaderIconButton(
                icon: Icons.share_rounded,
                busy: _sharing,
                tooltip: 'Partager en image',
                onTap: games.isEmpty ? null : _share,
              ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SegmentedPills<int>(
              options: [
                (0, 'Toujours', null),
                (1, '${now.year}', null),
                (2, '30 jours', null),
              ],
              selected: _period,
              onChanged: (v) => setState(() => _period = v),
            ),
          ),
          Expanded(
            child: games.isEmpty
                ? const Center(
                    child: Text('Aucune partie sur cette période.',
                        style: TextStyle(color: AppColors.textMuted)))
                : SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    child: RepaintBoundary(
                      key: _shotKey,
                      child: Container(
                        color: AppColors.bg,
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          // ── Grand chiffre ──
                          Container(
                            padding: const EdgeInsets.all(18),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              gradient: const LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFFE5383B), Color(0xFF7A1418), Color(0xFF1B0F2E)],
                              ),
                            ),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                const Icon(Icons.auto_awesome_rounded, color: Colors.white70, size: 16),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text('BILAN RÉTRO · ${periodLabel.toUpperCase()}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
                                ),
                              ]),
                              const SizedBox(height: 10),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(_dur(totalTime),
                                    style: const TextStyle(color: Colors.white, fontSize: 46, fontWeight: FontWeight.w900, height: 1.0, letterSpacing: -1)),
                              ),
                              const Text('de jeu',
                                  style: TextStyle(color: Colors.white70, fontSize: 14, fontWeight: FontWeight.w600)),
                              const SizedBox(height: 16),
                              Row(children: [
                                Expanded(child: _heroStat('${games.length}', 'jeux joués')),
                                Expanded(child: _heroStat('$totalCount', 'parties lancées')),
                                Expanded(child: _heroStat('${systems.length}', 'systèmes')),
                              ]),
                            ]),
                          ),

                          // ── Jeu n°1 ──
                          if (top != null) ...[
                            const SectionLabel('Ton jeu n°1', icon: Icons.emoji_events_rounded),
                            _topGameCard(top, totalTime),
                          ],

                          // ── Top 5 jeux ──
                          if (byTime.length > 1) ...[
                            const SectionLabel('Top 5 par temps de jeu', icon: Icons.timer_rounded),
                            UiCard(
                              child: Column(children: [
                                for (var i = 0; i < byTime.length && i < 5; i++) ...[
                                  if (i > 0) const SizedBox(height: 12),
                                  _rankBar(i, '${byTime[i]['name'] ?? ''}', '${byTime[i]['_systemFullname'] ?? ''}',
                                      _dur(_time(byTime[i])), _time(byTime[i]) / _time(byTime.first)),
                                ],
                              ]),
                            ),
                          ],

                          // ── Systèmes ──
                          if (systems.isNotEmpty) ...[
                            const SectionLabel('Systèmes préférés', icon: Icons.videogame_asset_rounded),
                            UiCard(
                              child: Column(children: [
                                for (var i = 0; i < systems.length && i < 5; i++) ...[
                                  if (i > 0) const SizedBox(height: 12),
                                  _systemRow(i, systems[i].key, systems[i].value, totalTime, systems.first.value.$1),
                                ],
                              ]),
                            ),
                          ],

                          // ── Genres ──
                          if (genres.isNotEmpty) ...[
                            const SectionLabel('Genres préférés', icon: Icons.category_rounded),
                            Wrap(spacing: 8, runSpacing: 8, children: [
                              for (var i = 0; i < genres.length && i < 6; i++)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: i == 0 ? UiColors.purple.withValues(alpha: 0.2) : AppColors.surface,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: i == 0 ? UiColors.purple.withValues(alpha: 0.5) : AppColors.border),
                                  ),
                                  child: Text(
                                    '${genres[i].key} · ${totalTime > 0 ? (genres[i].value * 100 / totalTime).round() : 0} %',
                                    style: TextStyle(
                                        color: i == 0 ? AppColors.text : AppColors.textSecondary,
                                        fontSize: 12.5,
                                        fontWeight: i == 0 ? FontWeight.w800 : FontWeight.w600),
                                  ),
                                ),
                            ]),
                          ],

                          // ── Records ──
                          const SectionLabel('Records', icon: Icons.military_tech_rounded),
                          GridView.count(
                            crossAxisCount: 2,
                            shrinkWrap: true,
                            padding: EdgeInsets.zero,
                            physics: const NeverScrollableScrollPhysics(),
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: 1.35,
                            children: [
                              _fact(Icons.replay_rounded, AppColors.success, 'Le plus lancé',
                                  byCount.isEmpty ? '—' : '${byCount.first['name']}',
                                  byCount.isEmpty ? '' : '${_count(byCount.first)} parties'),
                              _fact(Icons.hourglass_bottom_rounded, AppColors.warning, 'Marathon',
                                  marathon.isEmpty ? '—' : '${marathon.first['name']}',
                                  marathon.isEmpty ? '' : '${_dur(_time(marathon.first) ~/ _count(marathon.first))} par partie'),
                              _fact(Icons.schedule_rounded, UiColors.info, 'Partie moyenne',
                                  totalCount > 0 ? _dur(totalTime ~/ totalCount) : '—', 'tous jeux confondus'),
                              _fact(Icons.visibility_off_rounded, UiColors.cyan, 'Testés une fois',
                                  '$once', 'jeux lancés une seule fois'),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Center(
                            child: Text(
                              'Foclabroc Remote · ${_two(now.day)}/${_two(now.month)}/${now.year}',
                              style: const TextStyle(color: AppColors.textMuted, fontSize: 11),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),
          ),
        ]),
      ),
    );
  }

  Widget _heroStat(String value, String label) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
        ),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 11)),
      ]);

  Widget _logo(String sys, {double w = 52, double h = 40}) {
    final logo = widget.logos[sys];
    final tint = systemTint(sys);
    return Container(
      width: w,
      height: h,
      padding: const EdgeInsets.all(5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [Color.alphaBlend(tint.withValues(alpha: 0.45), AppColors.surfaceHigh), AppColors.surfaceHigh]),
        borderRadius: BorderRadius.circular(10),
      ),
      child: logo == null
          ? Text(sys.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 9, fontWeight: FontWeight.w800))
          : (logo.isNotEmpty && logo[0] == 0x3C
              ? SvgPicture.memory(logo, fit: BoxFit.contain)
              : Image.memory(logo, fit: BoxFit.contain)),
    );
  }

  Widget _topGameCard(Map<String, dynamic> g, int totalTime) {
    final sys = '${g['_systemName']}';
    final tint = systemTint(sys);
    final pct = totalTime > 0 ? (_time(g) * 100 / totalTime).round() : 0;
    return UiCard(
      tint: tint,
      child: Row(children: [
        _logo(sys, w: 64, h: 50),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${g['name'] ?? ''}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.text, fontSize: 17, fontWeight: FontWeight.w800, height: 1.2)),
            const SizedBox(height: 4),
            Text('${g['_systemFullname'] ?? sys}', style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              InfoChip(icon: Icons.timer_rounded, label: _dur(_time(g)), color: AppColors.text),
              InfoChip(icon: Icons.replay_rounded, label: '${_count(g)} parties'),
              InfoChip(icon: Icons.pie_chart_rounded, label: '$pct % du total'),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _rankBar(int i, String name, String sub, String value, double ratio) {
    final c = i == 0 ? AppColors.warning : UiColors.info;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 22,
          child: Text('${i + 1}', style: TextStyle(color: c, fontSize: 14, fontWeight: FontWeight.w900)),
        ),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
            Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.textMuted, fontSize: 11)),
          ]),
        ),
        const SizedBox(width: 8),
        Text(value, style: const TextStyle(color: AppColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
      ]),
      Padding(
        padding: const EdgeInsets.only(left: 22, top: 6),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: ratio.clamp(0.0, 1.0),
            minHeight: 6,
            color: c,
            backgroundColor: Colors.white.withValues(alpha: 0.08),
          ),
        ),
      ),
    ]);
  }

  Widget _systemRow(int i, String sys, (int, int, String) v, int totalTime, int maxTime) {
    final pct = totalTime > 0 ? (v.$1 * 100 / totalTime).round() : 0;
    return Row(children: [
      _logo(sys),
      const SizedBox(width: 12),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Text(v.$3,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: 8),
            Text('$pct %', style: TextStyle(color: i == 0 ? AppColors.warning : AppColors.textSecondary, fontSize: 13, fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: maxTime > 0 ? v.$1 / maxTime : 0,
              minHeight: 6,
              color: i == 0 ? AppColors.warning : systemTint(sys),
              backgroundColor: Colors.white.withValues(alpha: 0.08),
            ),
          ),
          const SizedBox(height: 3),
          Text('${_dur(v.$1)} · ${v.$2} jeux', style: const TextStyle(color: AppColors.textMuted, fontSize: 11)),
        ]),
      ),
    ]);
  }

  Widget _fact(IconData icon, Color color, String label, String value, String sub) => UiCard(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            IconTile(icon, color, size: 26, radius: 8, iconSize: 15),
            const SizedBox(width: 8),
            Expanded(
              child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 11)),
            ),
          ]),
          const SizedBox(height: 8),
          Text(value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.text, fontSize: 13.5, fontWeight: FontWeight.w800, height: 1.2)),
          const Spacer(),
          if (sub.isNotEmpty)
            Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 11)),
        ]),
      );
}
