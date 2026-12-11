import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/screenscraper_service.dart';
import '../services/ssh_service.dart';
import '../theme/app_theme.dart';
import 'ui_kit.dart';

// Scraping a game with ScreenScraper: search, results on the phone,
// choice of the game and media. Writing to Batocera is done by the game
// page (same sequence as metadata editing).

/// Choice made by the user.
class ScrapeChoice {
  final ScrapeResult result;
  final List<ScrapeMedia> medias;
  final bool writeText;
  const ScrapeChoice(this.result, this.medias, this.writeText);
}

const _mediaLabels = <String, (String, IconData)>{
  'image': ('Image (screenshot)', Icons.image_rounded),
  'thumbnail': ('Thumbnail (box art)', Icons.photo_album_rounded),
  'marquee': ('Logo', Icons.title_rounded),
  'video': ('Video', Icons.movie_rounded),
  'fanart': ('Fanart', Icons.wallpaper_rounded),
  'boxback': ('Box back', Icons.flip_rounded),
  'manual': ('Manual', Icons.menu_book_rounded),
  'map': ('Map', Icons.map_rounded),
  'titleshot': ("Title screen", Icons.tv_rounded),
  'bezel': ('Bezel 16:9', Icons.crop_16_9_rounded),
};

/// ScreenScraper credentials (developer ID + fallback account).
Future<bool> showScreenScraperCredentials(BuildContext context) async {
  final (devId, devPass) = await ScreenScraperPrefs.personalDev();
  final (user, pass) = await ScreenScraperPrefs.user();
  final idCtrl = TextEditingController(text: devId);
  final pwCtrl = TextEditingController(text: devPass);
  final uCtrl = TextEditingController(text: user);
  final upCtrl = TextEditingController(text: pass);
  if (!context.mounted) return false;
  InputDecoration deco(String label) => InputDecoration(
        labelText: label,
        isDense: true,
        filled: true,
        fillColor: AppColors.bg,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
      );
  final ok = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('ScreenScraper credentials', style: TextStyle(fontSize: 16)),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            ScreenScraperPrefs.hasBuiltIn
                ? "The app already has its ScreenScraper developer ID: nothing to enter below, "
                    "unless you want to use your own (optional)."
                : "Batocera's scraper uses a secret developer ID that belongs to Batocera. "
                    "To scrape from the app you need your own: it's free, ask for it on the "
                    "screenscraper.fr forum (\"API / developers\" section).",
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.35),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => launchUrl(Uri.parse('https://www.screenscraper.fr/'),
                  mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('Open screenscraper.fr'),
            ),
          ),
          TextField(controller: idCtrl, decoration: deco('Developer ID (devid)')),
          const SizedBox(height: 8),
          TextField(controller: pwCtrl, obscureText: true, decoration: deco('Developer password')),
          const SizedBox(height: 16),
          const Text(
            "Your ScreenScraper account is read from Batocera (Scraper → ScreenScraper). "
            "If it isn't there, you can enter it here:",
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.35),
          ),
          const SizedBox(height: 8),
          TextField(controller: uCtrl, decoration: deco('ScreenScraper account (optional)')),
          const SizedBox(height: 8),
          TextField(controller: upCtrl, obscureText: true, decoration: deco('Account password')),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
      ],
    ),
  );
  if (ok == true) {
    await ScreenScraperPrefs.setDev(idCtrl.text, pwCtrl.text);
    await ScreenScraperPrefs.setUser(uCtrl.text, upCtrl.text);
  }
  return ok == true;
}

/// ScreenScraper account quota (account read from Batocera).
Future<void> showScreenScraperQuota(BuildContext context, SshService ssh) async {
  final svc = ScreenScraperService(ssh);
  final future = () async {
    final c = await svc.loadContext('', '');
    if (c.user.isEmpty) return <String, String>{'_none': '1'};
    return {...await svc.quota(c), '_user': c.user};
  }();
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('My ScreenScraper quota', style: TextStyle(fontSize: 16)),
      content: FutureBuilder<Map<String, String>>(
        future: future,
        builder: (ctx, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()));
          }
          if (snap.hasError) {
            return Text('Quota unavailable : ${snap.error}', style: const TextStyle(color: AppColors.textSecondary));
          }
          final q = snap.data ?? const {};
          if (q.containsKey('_none')) {
            return const Text('No ScreenScraper account: enter it in Batocera (Scraper → ScreenScraper) or in the scraper credentials.', style: TextStyle(color: AppColors.textSecondary, height: 1.35));
          }
          Widget row(String label, String? a, [String? b]) {
            if ((a ?? '').isEmpty) return const SizedBox.shrink();
            final n = int.tryParse(a!), m = int.tryParse(b ?? '');
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(label, style: const TextStyle(color: AppColors.textSecondary, fontSize: 13))),
                  Text(b == null || b.isEmpty ? a : '$a / $b',
                      style: const TextStyle(color: AppColors.text, fontSize: 13, fontWeight: FontWeight.w700)),
                ]),
                if (n != null && m != null && m > 0) ...[
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: (n / m).clamp(0.0, 1.0),
                    minHeight: 5,
                    borderRadius: BorderRadius.circular(3),
                    color: n / m > 0.9 ? AppColors.danger : (n / m > 0.7 ? AppColors.warning : AppColors.success),
                    backgroundColor: AppColors.bg,
                  ),
                ],
              ]),
            );
          }
          return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            row('Account', q['_user']),
            row('Level', q['niveau']),
            row('Requests today', q['requeststoday'], q['maxrequestsperday']),
            row('Games not found today', q['requestskotoday'], q['maxrequestskoperday']),
            row('Requests per minute', q['maxrequestspermin']),
            row('Simultaneous requests', q['maxthreads']),
          ]);
        },
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
    ),
  );
}

/// Opens the ScreenScraper search for a game.
Future<ScrapeChoice?> showScrapeSheet(
  BuildContext context, {
  required SshService ssh,
  required String system,
  required String romPath,
  required String gameName,
}) {
  return showModalBottomSheet<ScrapeChoice>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (_) => _ScrapeSheet(service: ScreenScraperService(ssh), system: system, romPath: romPath, gameName: gameName),
  );
}

/// Search name from the game name (without "(Europe)", "[!]"… tags).
String scrapeQueryFrom(String name) {
  var q = name;
  final dot = q.lastIndexOf('.');
  if (dot > 0 && q.length - dot <= 5) q = q.substring(0, dot);
  q = q.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ').replaceAll('_', ' ');
  return q.replaceAll(RegExp(r'\s+'), ' ').trim();
}

class _ScrapeSheet extends StatefulWidget {
  final ScreenScraperService service;
  final String system;
  final String romPath;
  final String gameName;
  const _ScrapeSheet({required this.service, required this.system, required this.romPath, required this.gameName});

  @override
  State<_ScrapeSheet> createState() => _ScrapeSheetState();
}

class _ScrapeSheetState extends State<_ScrapeSheet> {
  late final TextEditingController _query;
  ScrapeContext? _ctx;
  List<ScrapeResult>? _results;
  ScrapeResult? _selected;
  final _chosen = <String>{};
  bool _writeText = true;
  bool _resize = true;
  final _variantPick = <String, ScrapeMedia>{}; // chosen variant per media
  Map<String, String>? _quota;
  bool _busy = true;
  String? _error;
  bool _needCreds = false;

  @override
  void initState() {
    super.initState();
    _query = TextEditingController(text: scrapeQueryFrom(widget.gameName));
    _start();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() { _busy = true; _error = null; _needCreds = false; });
    try {
      final (id, pw) = await ScreenScraperPrefs.dev();
      if (id.isEmpty || pw.isEmpty) {
        if (mounted) setState(() { _busy = false; _needCreds = true; });
        return;
      }
      _ctx ??= await widget.service.loadContext(widget.system, widget.romPath);
      _loadQuota();
      await _search();
    } on ScreenScraperException catch (e) {
      if (mounted) setState(() { _busy = false; _error = e.message; _needCreds = e.credentials; });
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = e.toString(); });
    }
  }

  Future<void> _loadQuota() async {
    final c = _ctx;
    if (c == null || _quota != null) return;
    try {
      final q = await widget.service.quota(c);
      if (mounted && q.isNotEmpty) setState(() => _quota = q);
    } catch (_) {}
  }

  Future<void> _search() async {
    final ctx = _ctx;
    if (ctx == null) return _start();
    setState(() { _busy = true; _error = null; _selected = null; });
    try {
      final r = await widget.service.search(ctx, romPath: widget.romPath, query: _query.text);
      if (mounted) setState(() { _results = r; _busy = false; });
    } on ScreenScraperException catch (e) {
      if (mounted) setState(() { _busy = false; _error = e.message; _needCreds = e.credentials; });
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = e.toString(); });
    }
  }

  void _open(ScrapeResult r) {
    setState(() {
      _selected = r;
      _chosen
        ..clear()
        ..addAll(r.medias.keys.where((t) => _ctx?.wanted.contains(t) ?? false));
      _writeText = true;
      _variantPick.clear();
    });
  }

  ScrapeMedia? _mediaFor(ScrapeResult r, String tag) => _variantPick[tag] ?? r.medias[tag];

  // Choice of a variant (other region, 3D box, HD logo…)
  Future<void> _pickVariant(ScrapeResult r, String tag, String label) async {
    final list = ScreenScraperService.variants(r, tag);
    final cur = _mediaFor(r, tag)?.url;
    final m = await showModalBottomSheet<ScrapeMedia>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => Column(children: [
          const SizedBox(height: 8),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 6),
            child: Row(children: [
              Expanded(
                child: Text('$label · ${list.length} variants',
                    style: const TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
              ),
            ]),
          ),
          Expanded(
            child: GridView.count(
              controller: scroll,
              crossAxisCount: 3,
              padding: EdgeInsets.fromLTRB(14, 4, 14, 16 + MediaQuery.of(ctx).viewPadding.bottom),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.78,
              children: [
                for (final v in list)
                  GestureDetector(
                    onTap: () => Navigator.of(ctx).pop(v),
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppColors.bg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: v.url == cur ? AppColors.accent : AppColors.border, width: v.url == cur ? 2 : 1),
                      ),
                      padding: const EdgeInsets.all(6),
                      child: Column(children: [
                        Expanded(
                          child: const {'video', 'manual'}.contains(tag)
                              ? const Center(child: Icon(Icons.play_circle_rounded, color: AppColors.textSecondary, size: 34))
                              : ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.network(ScreenScraperService.resized(v, 300).url,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, __, ___) =>
                                          const Icon(Icons.broken_image_rounded, color: AppColors.textMuted)),
                                ),
                        ),
                        const SizedBox(height: 4),
                        Text(_variantLabel(v),
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppColors.textSecondary, fontSize: 10.5)),
                      ]),
                    ),
                  ),
              ],
            ),
          ),
        ]),
      ),
    );
    if (m != null && mounted) {
      setState(() {
        _variantPick[tag] = m;
        _chosen.add(tag);
      });
    }
  }

  static const _typeLabels = {
    'ss': 'Screenshot',
    'sstitle': 'Title screen',
    'mixrbv1': 'Mix 1',
    'mixrbv2': 'Mix 2',
    'box-2D': '2D box',
    'box-3D': '3D box',
    'wheel': 'Logo',
    'wheel-hd': 'Logo HD',
    'wheel-steel': 'Steel logo',
    'wheel-carbon': 'Carbon logo',
    'screenmarqueesmall': 'Marquee',
    'screenmarquee': 'Large marquee',
    'video-normalized': 'Normalized video',
    'video': 'Video',
    'box-2D-back': 'Box back',
    'manuel': 'Manual',
    'maps': 'Map',
    'fanart': 'Fanart',
    'bezel-16-9': 'Bezel 16:9',
    'bezel-4-3': 'Bezel 4:3',
  };

  String _variantLabel(ScrapeMedia m) {
    final t = _typeLabels[m.ssType] ?? m.ssType;
    return m.region.isEmpty ? t : '$t · ${m.region.toUpperCase()}';
  }

  String _quotaText() {
    final q = _quota!;
    final today = q['requeststoday'] ?? '?';
    final max = q['maxrequestsperday'] ?? '?';
    return 'ScreenScraper quota today: $today / $max requests';
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewPadding.bottom;
    final kb = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: kb),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.92,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (ctx, scroll) => Column(children: [
          const SizedBox(height: 8),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 4, 0),
            child: Row(children: [
              if (_selected != null)
                IconButton(
                  onPressed: () => setState(() => _selected = null),
                  icon: const Icon(Icons.arrow_back_rounded, color: AppColors.textSecondary),
                )
              else
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Icon(Icons.travel_explore_rounded, color: AppColors.accent),
                ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Scrape (ScreenScraper)',
                      style: TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
                  Text(widget.gameName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
                ]),
              ),
              IconButton(
                tooltip: 'Credentials',
                onPressed: () async {
                  if (await showScreenScraperCredentials(context)) _start();
                },
                icon: const Icon(Icons.key_rounded, size: 20, color: AppColors.textMuted),
              ),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded, size: 20, color: AppColors.textMuted),
              ),
            ]),
          ),
          if (_busy) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
          Expanded(child: _selected != null ? _detail(scroll, bottom) : _list(scroll, bottom)),
        ]),
      ),
    );
  }

  // ── Search + results ──
  Widget _list(ScrollController scroll, double bottom) {
    return ListView(controller: scroll, padding: EdgeInsets.fromLTRB(14, 10, 14, 24 + bottom), children: [
      if (_needCreds) ...[
        UiCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Row(children: [
              Icon(Icons.key_rounded, color: AppColors.warning),
              SizedBox(width: 10),
              Expanded(
                child: Text('Developer ID required',
                    style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: 8),
            Text(
              _error ??
                  "Batocera's scraper keeps its developer ID secret: to scrape from the app, "
                      "enter your own (free, ask for it on the screenscraper.fr forum).",
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.35),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: () async {
                  if (await showScreenScraperCredentials(context)) _start();
                },
                icon: const Icon(Icons.key_rounded, size: 18),
                label: const Text('Enter credentials'),
              ),
            ),
          ]),
        ),
      ] else ...[
        Row(children: [
          Expanded(
            child: TextField(
              controller: _query,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: 'Game name',
                isDense: true,
                filled: true,
                fillColor: AppColors.bg,
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(onPressed: _busy ? null : _search, child: const Text('Search')),
        ]),
        const SizedBox(height: 6),
        const Text(
          "The search first tries the file fingerprint (exact match, like Batocera), then the name.",
          style: TextStyle(color: AppColors.textMuted, fontSize: 11.5, height: 1.3),
        ),
        if (_quota != null) ...[
          const SizedBox(height: 4),
          Row(children: [
            const Icon(Icons.speed_rounded, size: 14, color: AppColors.textMuted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(_quotaText(), style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
            ),
          ]),
        ],
        const SizedBox(height: 10),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(children: [
              const Icon(Icons.error_outline_rounded, color: AppColors.warning, size: 36),
              const SizedBox(height: 8),
              SelectableText(_error!,
                  textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textSecondary)),
              const SizedBox(height: 8),
              TextButton(onPressed: _start, child: const Text('Retry')),
            ]),
          )
        else if (_busy && _results == null)
          for (var i = 0; i < 5; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Shimmer(
                child: Container(
                  height: 86,
                  decoration: BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.circular(14)),
                ),
              ),
            )
        else if ((_results ?? const []).isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('No game found. Try another name.',
                textAlign: TextAlign.center, style: TextStyle(color: AppColors.textMuted)),
          )
        else
          for (final r in _results!) _resultCard(r),
      ],
    ]);
  }

  Widget _thumb(String url, {double w = 64, double h = 80}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: w,
        height: h,
        color: AppColors.bg,
        child: url.isEmpty
            ? const Icon(Icons.image_not_supported_rounded, color: AppColors.textMuted)
            : Image.network(
                url,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_rounded, color: AppColors.textMuted),
                loadingBuilder: (_, child, p) => p == null
                    ? child
                    : const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
              ),
      ),
    );
  }

  Widget _resultCard(ScrapeResult r) {
    final sub = [r.system, r.year, r.publisher].where((s) => s.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: UiCard(
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _open(r),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(children: [
              _thumb(r.previewUrl),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (r.exact)
                    Container(
                      margin: const EdgeInsets.only(bottom: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.success.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text('Exact match',
                          style: TextStyle(color: AppColors.success, fontSize: 10.5, fontWeight: FontWeight.w700)),
                    ),
                  Text(r.name.isEmpty ? '?' : r.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.text, fontSize: 14.5, fontWeight: FontWeight.w700)),
                  if (sub.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(sub,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                  ],
                  const SizedBox(height: 4),
                  Text('${r.medias.length} media',
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
                ]),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.textMuted),
            ]),
          ),
        ),
      ),
    );
  }

  // ── Result detail: info + media choice ──
  Widget _detail(ScrollController scroll, double bottom) {
    final r = _selected!;
    Widget info(String label, String v) => v.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(
                width: 92,
                child: Text(label, style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5)),
              ),
              Expanded(child: Text(v, style: const TextStyle(color: AppColors.text, fontSize: 12.5))),
            ]),
          );
    final date = r.releaseDate.length >= 8
        ? '${r.releaseDate.substring(6, 8)}/${r.releaseDate.substring(4, 6)}/${r.releaseDate.substring(0, 4)}'
        : r.year;
    final note = double.tryParse(r.rating);
    return Column(children: [
      Expanded(
        child: ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(14, 10, 14, 16), children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _thumb(r.previewUrl, w: 90, h: 112),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.name, style: const TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                info('System', r.system),
                info('Release', date),
                info('Genre', r.genre),
                info('Developer', r.developer),
                info('Publisher', r.publisher),
                info('Players', r.players),
                if (note != null) info('Rating', '${(note * 20).round()} / 20'),
              ]),
            ),
          ]),
          if (r.desc.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(r.desc,
                maxLines: 8,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.4)),
          ],
          const SizedBox(height: 12),
          GroupCard(children: [
            SwitchListTile(
              value: _writeText,
              onChanged: (v) => setState(() => _writeText = v),
              title: const Text('Replace the texts',
                  style: TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w600)),
              subtitle: const Text('Name, description, genre, date, developer, publisher, players, rating',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
            ),
            if ((_ctx?.resize ?? 0) > 0)
              SwitchListTile(
                value: _resize,
                onChanged: (v) => setState(() => _resize = v),
                title: Text('Shrink the images (${_ctx!.resize} px)',
                    style: const TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('Screenshot, box art, logo and title screen, like Batocera\'s scraper',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
              ),
          ]),
          const SectionLabel('Media to download', icon: Icons.perm_media_rounded),
          if (r.medias.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No media for this game.', style: TextStyle(color: AppColors.textMuted)),
            )
          else
            GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.68,
              children: [
                for (final e in _mediaLabels.entries)
                  if (r.medias.containsKey(e.key)) _mediaTile(r, e.key, e.value.$1, e.value.$2, _mediaFor(r, e.key)!),
              ],
            ),
          const SizedBox(height: 8),
          const Text(
            "\"Replaces\": the game already has this media, it will be replaced at the same place (same folder, "
            "same name). \"New\": it will be added with the folder and naming of the system's other games, "
            "or else those of Batocera's scraper.",
            style: TextStyle(color: AppColors.textMuted, fontSize: 11.5, height: 1.3),
          ),
        ]),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(14, 8, 14, 12 + bottom),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: (!_writeText && _chosen.isEmpty)
                ? null
                : () => Navigator.of(context).pop(ScrapeChoice(
                      r,
                      [
                        for (final t in _mediaLabels.keys)
                          if (_chosen.contains(t) && _mediaFor(r, t) != null)
                            _resize ? ScreenScraperService.resized(_mediaFor(r, t)!, _ctx?.resize ?? 0) : _mediaFor(r, t)!,
                      ],
                      _writeText,
                    )),
            icon: const Icon(Icons.download_done_rounded),
            label: Text(_chosen.isEmpty
                ? 'Apply the texts'
                : 'Apply (${_chosen.length} media)'),
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
          ),
        ),
      ),
    ]);
  }

  Widget _mediaTile(ScrapeResult r, String tag, String label, IconData icon, ScrapeMedia m) {
    final on = _chosen.contains(tag);
    final nVar = ScreenScraperService.variants(r, tag).length;
    final isImage = !const {'video', 'manual'}.contains(tag);
    return GestureDetector(
      onTap: () => setState(() => on ? _chosen.remove(tag) : _chosen.add(tag)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        decoration: BoxDecoration(
          color: AppColors.bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: on ? AppColors.accent : AppColors.border, width: on ? 2 : 1),
        ),
        padding: const EdgeInsets.all(6),
        child: Column(children: [
          Expanded(
            child: Stack(children: [
              Positioned.fill(
                child: isImage
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(ScreenScraperService.resized(m, 300).url,
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => Icon(icon, color: AppColors.textMuted, size: 30)),
                      )
                    : Center(child: Icon(icon, color: AppColors.textSecondary, size: 34)),
              ),
              Positioned(
                top: 0,
                right: 0,
                child: Icon(on ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                    size: 20, color: on ? AppColors.accent : AppColors.textMuted),
              ),
              // Already present for this game (will be replaced) or new
              Positioned(
                top: 0,
                left: 0,
                child: Builder(builder: (_) {
                  final has = _ctx?.hasMedia(tag) ?? false;
                  final c = has ? AppColors.warning : AppColors.success;
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.bg.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: c.withValues(alpha: 0.7)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(has ? Icons.sync_rounded : Icons.add_rounded, size: 11, color: c),
                      const SizedBox(width: 2),
                      Text(has ? 'Replaces' : 'New',
                          style: TextStyle(color: c, fontSize: 9.5, fontWeight: FontWeight.w800)),
                    ]),
                  );
                }),
              ),
            ]),
          ),
          const SizedBox(height: 4),
          Text(label,
              maxLines: 1,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: on ? AppColors.text : AppColors.textSecondary,
                  fontSize: 11,
                  fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
          if (nVar > 1)
            GestureDetector(
              onTap: () => _pickVariant(r, tag, label),
              child: Container(
                margin: const EdgeInsets.only(top: 3),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.swap_horiz_rounded, size: 13, color: AppColors.accent),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text('$nVar variants',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: AppColors.accent, fontSize: 10.5, fontWeight: FontWeight.w700)),
                  ),
                ]),
              ),
            )
          else
            Text(_variantLabel(m),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: AppColors.textMuted, fontSize: 10)),
        ]),
      ),
    );
  }
}
