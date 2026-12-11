import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/screenscraper_service.dart';
import '../services/ssh_service.dart';
import '../theme/app_theme.dart';
import 'ui_kit.dart';

// Scrap d'un jeu avec ScreenScraper : recherche, résultats sur le téléphone,
// choix du jeu et des médias. L'écriture sur la Batocera est faite par la
// fiche du jeu (même enchaînement que l'édition des métadonnées).

/// Choix fait par l'utilisateur.
class ScrapeChoice {
  final ScrapeResult result;
  final List<ScrapeMedia> medias;
  final bool writeText;
  const ScrapeChoice(this.result, this.medias, this.writeText);
}

const _mediaLabels = <String, (String, IconData)>{
  'image': ('Image (capture)', Icons.image_rounded),
  'thumbnail': ('Vignette (jaquette)', Icons.photo_album_rounded),
  'marquee': ('Logo', Icons.title_rounded),
  'video': ('Vidéo', Icons.movie_rounded),
  'fanart': ('Fanart', Icons.wallpaper_rounded),
  'boxback': ('Dos de boîte', Icons.flip_rounded),
  'manual': ('Manuel', Icons.menu_book_rounded),
  'map': ('Carte', Icons.map_rounded),
  'titleshot': ("Écran titre", Icons.tv_rounded),
  'bezel': ('Bezel 16:9', Icons.crop_16_9_rounded),
};

/// Identifiants ScreenScraper (identifiant développeur + compte de secours).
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
      title: const Text('Identifiants ScreenScraper', style: TextStyle(fontSize: 16)),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            ScreenScraperPrefs.hasBuiltIn
                ? "L'appli a déjà son identifiant développeur ScreenScraper : rien à saisir ci-dessous, "
                    "sauf si tu veux utiliser le tien (facultatif)."
                : "Le scraper de Batocera utilise un identifiant développeur secret, propre à Batocera. "
                    "Pour scraper depuis l'appli, il faut le tien : il est gratuit, demande-le sur le forum "
                    "de screenscraper.fr (rubrique « API / développeurs »).",
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.35),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => launchUrl(Uri.parse('https://www.screenscraper.fr/'),
                  mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new_rounded, size: 16),
              label: const Text('Ouvrir screenscraper.fr'),
            ),
          ),
          TextField(controller: idCtrl, decoration: deco('Identifiant développeur (devid)')),
          const SizedBox(height: 8),
          TextField(controller: pwCtrl, obscureText: true, decoration: deco('Mot de passe développeur')),
          const SizedBox(height: 16),
          const Text(
            "Ton compte ScreenScraper est lu dans Batocera (Scraper → ScreenScraper). "
            "S'il n'y est pas, tu peux le saisir ici :",
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5, height: 1.35),
          ),
          const SizedBox(height: 8),
          TextField(controller: uCtrl, decoration: deco('Compte ScreenScraper (facultatif)')),
          const SizedBox(height: 8),
          TextField(controller: upCtrl, obscureText: true, decoration: deco('Mot de passe du compte')),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
        TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
      ],
    ),
  );
  if (ok == true) {
    await ScreenScraperPrefs.setDev(idCtrl.text, pwCtrl.text);
    await ScreenScraperPrefs.setUser(uCtrl.text, upCtrl.text);
  }
  return ok == true;
}

/// Quota du compte ScreenScraper (compte lu dans Batocera).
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
      title: const Text('Mon quota ScreenScraper', style: TextStyle(fontSize: 16)),
      content: FutureBuilder<Map<String, String>>(
        future: future,
        builder: (ctx, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const SizedBox(height: 80, child: Center(child: CircularProgressIndicator()));
          }
          if (snap.hasError) {
            return Text('Quota indisponible : ${snap.error}', style: const TextStyle(color: AppColors.textSecondary));
          }
          final q = snap.data ?? const {};
          if (q.containsKey('_none')) {
            return const Text('Aucun compte ScreenScraper : renseigne-le dans Batocera (Scraper → ScreenScraper) ou dans les identifiants du scraper.', style: TextStyle(color: AppColors.textSecondary, height: 1.35));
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
            row('Compte', q['_user']),
            row('Niveau', q['niveau']),
            row('Requêtes aujourd\'hui', q['requeststoday'], q['maxrequestsperday']),
            row('Jeux non trouvés aujourd\'hui', q['requestskotoday'], q['maxrequestskoperday']),
            row('Requêtes par minute', q['maxrequestspermin']),
            row('Requêtes simultanées', q['maxthreads']),
          ]);
        },
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer'))],
    ),
  );
}

/// Ouvre la recherche ScreenScraper pour un jeu.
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

/// Nom de recherche à partir du nom du jeu (sans tags « (Europe) », « [!] »…).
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
  final _variantPick = <String, ScrapeMedia>{}; // variante choisie par média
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

  // Choix d'une variante (autre région, boîte 3D, logo HD…)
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
                child: Text('$label · ${list.length} variantes',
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
    'ss': 'Capture',
    'sstitle': 'Écran titre',
    'mixrbv1': 'Mix 1',
    'mixrbv2': 'Mix 2',
    'box-2D': 'Boîte 2D',
    'box-3D': 'Boîte 3D',
    'wheel': 'Logo',
    'wheel-hd': 'Logo HD',
    'wheel-steel': 'Logo acier',
    'wheel-carbon': 'Logo carbone',
    'screenmarqueesmall': 'Marquee',
    'screenmarquee': 'Marquee large',
    'video-normalized': 'Vidéo normalisée',
    'video': 'Vidéo',
    'box-2D-back': 'Dos de boîte',
    'manuel': 'Manuel',
    'maps': 'Carte',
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
    return 'Quota ScreenScraper du jour : $today / $max requêtes';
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
                  const Text('Scraper (ScreenScraper)',
                      style: TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800)),
                  Text(widget.gameName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textSecondary, fontSize: 12.5)),
                ]),
              ),
              IconButton(
                tooltip: 'Identifiants',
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

  // ── Recherche + résultats ──
  Widget _list(ScrollController scroll, double bottom) {
    return ListView(controller: scroll, padding: EdgeInsets.fromLTRB(14, 10, 14, 24 + bottom), children: [
      if (_needCreds) ...[
        UiCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Row(children: [
              Icon(Icons.key_rounded, color: AppColors.warning),
              SizedBox(width: 10),
              Expanded(
                child: Text('Identifiant développeur nécessaire',
                    style: TextStyle(color: AppColors.text, fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: 8),
            Text(
              _error ??
                  "Le scraper de Batocera garde son identifiant développeur secret : pour scraper depuis "
                      "l'appli, saisis le tien (gratuit, à demander sur le forum de screenscraper.fr).",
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
                label: const Text('Saisir les identifiants'),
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
                hintText: 'Nom du jeu',
                isDense: true,
                filled: true,
                fillColor: AppColors.bg,
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(onPressed: _busy ? null : _search, child: const Text('Chercher')),
        ]),
        const SizedBox(height: 6),
        const Text(
          "La recherche essaie d'abord l'empreinte du fichier (correspondance exacte, comme Batocera), puis le nom.",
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
              TextButton(onPressed: _start, child: const Text('Réessayer')),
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
            child: Text('Aucun jeu trouvé. Essaie un autre nom.',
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
                      child: const Text('Correspondance exacte',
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
                  Text('${r.medias.length} média${r.medias.length > 1 ? 's' : ''}',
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

  // ── Détail d'un résultat : infos + choix des médias ──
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
                info('Système', r.system),
                info('Sortie', date),
                info('Genre', r.genre),
                info('Développeur', r.developer),
                info('Éditeur', r.publisher),
                info('Joueurs', r.players),
                if (note != null) info('Note', '${(note * 20).round()} / 20'),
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
              title: const Text('Remplacer les textes',
                  style: TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w600)),
              subtitle: const Text('Nom, description, genre, date, développeur, éditeur, joueurs, note',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
            ),
            if ((_ctx?.resize ?? 0) > 0)
              SwitchListTile(
                value: _resize,
                onChanged: (v) => setState(() => _resize = v),
                title: Text('Réduire les images (${_ctx!.resize} px)',
                    style: const TextStyle(color: AppColors.text, fontSize: 14, fontWeight: FontWeight.w600)),
                subtitle: const Text('Capture, jaquette, logo et écran titre, comme le scraper de Batocera',
                    style: TextStyle(color: AppColors.textMuted, fontSize: 12)),
              ),
          ]),
          const SectionLabel('Médias à télécharger', icon: Icons.perm_media_rounded),
          if (r.medias.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Aucun média pour ce jeu.', style: TextStyle(color: AppColors.textMuted)),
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
            "« Remplace » : le jeu a déjà ce média, il sera remplacé au même endroit (même dossier, même nom). "
            "« Nouveau » : il sera ajouté dans le dossier et avec le nommage des autres jeux du système, "
            "ou à défaut ceux du scraper de Batocera.",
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
                ? 'Appliquer les textes'
                : 'Appliquer (${_chosen.length} média${_chosen.length > 1 ? 's' : ''})'),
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
              // Déjà présent pour ce jeu (sera remplacé) ou nouveau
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
                      Text(has ? 'Remplace' : 'Nouveau',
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
                    child: Text('$nVar variantes',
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
