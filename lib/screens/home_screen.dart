import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/app_state.dart';
import '../services/update_check_service.dart';
import '../widgets/back_handler.dart';
import '../widgets/pending_scraps_dialog.dart';
import 'connect_screen.dart';
import 'virtual_pad_screen.dart';
import 'system_screen.dart';
import 'capture_screen.dart';
import 'ssh_terminal_screen.dart';
import 'file_manager_screen.dart';
import 'running_game_screen.dart';
import 'games_screen.dart';
import 'history_screen.dart';
import 'wine_tools_screen.dart';
import 'foclabroc_tools_screen.dart';
import 'links_screen.dart';
import 'mini_games_screen.dart';
import 'quiz_audio_service.dart';
import '../theme/app_theme.dart';
import '../models/ui_state.dart';
import '../widgets/update_installer.dart';
import '../widgets/whats_new_dialog.dart';
import 'settings_screen.dart';

const kAppVersion = '3.44-FR';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  int _index = 0;
  // Onglet « Jeu en cours » affiché ? (ses mesures CPU/RAM/temps de jeu
  // ne tournent que s'il est visible)
  final _runningVisible = ValueNotifier<bool>(false);
  bool _bannerDismissed = false; // bannière fermée par l'utilisateur (jusqu'à la reconnexion)
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _popLock = false; // évite les doubles appels MIUI

  bool _wasConnected = false;
  bool _pendingDialogShown = false; // évite de re-proposer en boucle
  bool _updateChecked = false; // check update une fois par lifecycle
  AppState? _appState; // gardé pour retirer le listener dans dispose()

  static const _tabs = [
    _TabInfo(icon: Icons.wifi_rounded,           label: 'Connexion'),
    _TabInfo(icon: Icons.gamepad_rounded,        label: 'Pad virtuel'),
    _TabInfo(icon: Icons.sports_esports_rounded, label: 'Jeu en cours'),
    _TabInfo(icon: Icons.library_books_rounded,  label: 'Bibliothèque'),
    _TabInfo(icon: Icons.history_rounded,        label: 'Historique'),
    _TabInfo(icon: Icons.camera_alt_rounded,     label: 'Capture'),
    _TabInfo(icon: Icons.terminal_rounded,       label: 'Terminal SSH'),
    _TabInfo(icon: Icons.folder_rounded,         label: 'Fichiers'),
    _TabInfo(icon: Icons.settings_rounded,       label: 'Système'),
    _TabInfo(icon: Icons.wine_bar_rounded,       label: 'Wine Tools'),
    _TabInfo(icon: Icons.build_circle_rounded,   label: 'Foclabroc Tools'),
    _TabInfo(icon: Icons.link_rounded,               label: 'Liens utiles'),
    _TabInfo(icon: Icons.tune_rounded,               label: 'Paramètres'),
    _TabInfo(icon: Icons.videogame_asset_rounded,    label: 'Mini jeux'),
  ];

  final List<GlobalKey<NavigatorState>> _navigatorKeys =
      List.generate(_tabs.length, (_) => GlobalKey<NavigatorState>());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Écoute les changements d'état de connexion
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final state = context.read<AppState>();
      _appState = state;
      _wasConnected = state.isConnected;
      state.addListener(_onAppStateChanged);
      // Si déjà connecté au démarrage, déclenche le check
      if (state.isConnected) _checkPendingScraps();
      // Check update GitHub indépendant de la connexion SSH
      WhatsNewDialog.maybeShow(context).whenComplete(() {
        if (mounted) _checkUpdate();
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _appState?.removeListener(_onAppStateChanged);
    _runningVisible.dispose();
    super.dispose();
  }

  void _onAppStateChanged() {
    final state = context.read<AppState>();
    final isNow = state.isConnected;
    if (isNow && !_wasConnected) {
      // Transition déconnecté → connecté
      _pendingDialogShown = false;
      _checkPendingScraps();
    } else if (!isNow && _wasConnected) {
      // Reset si on se déconnecte (au prochain reconnect on re-propose)
      _pendingDialogShown = false;
    }
    _wasConnected = isNow;
  }

  /// Scanne les pending et propose un dialog de finalisation s'il y en a.
  Future<void> _checkPendingScraps() async {
    if (_pendingDialogShown) return;
    _pendingDialogShown = true;
    final state = context.read<AppState>();
    try {
      // Petit délai pour laisser la connexion se stabiliser
      await Future.delayed(const Duration(milliseconds: 800));
      if (!mounted || !state.isConnected) return;
      final pending = await state.pendingService.listPending();
      if (pending.isEmpty || !mounted) return;
      final gameRunning = await state.pendingService.isGameRunning();
      if (!mounted) return;

      final result = await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        barrierDismissible: false,
        builder: (_) => PendingScrapsDialog(
          pending: pending,
          gameRunning: gameRunning,
        ),
      );
      if (result == true && mounted) {
        if (gameRunning) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Fermeture du jeu en cours...', style: TextStyle(color: Colors.white)),
            backgroundColor: AppColors.surface,
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 3),
          ));
          await state.pendingService.killRunningGame();
        }
        final n = await state.pendingService.finalizePending();
        if (mounted && n > 0) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Row(children: [
              const Icon(Icons.check_circle_rounded, color: AppColors.success, size: 18),
              const SizedBox(width: 10),
              Expanded(child: Text(
                n == 1 ? 'Scrap finalisé dans le gamelist' : '$n scraps finalisés dans le gamelist',
                style: const TextStyle(color: Colors.white))),
            ]),
            backgroundColor: AppColors.surface,
            behavior: SnackBarBehavior.floating,
          ));
        }
      }
    } catch (_) {
      // Échec silencieux : l'utilisateur verra le dialog au prochain démarrage
    }
  }

  /// Vérifie si une nouvelle version de l'app est disponible sur GitHub.
  /// Appelé une fois au démarrage du HomeScreen ; silent fail s'il n'y a pas
  /// d'internet, l'utilisateur ne sera juste pas notifié cette fois-ci.
  Future<void> _checkUpdate() async {
    if (_updateChecked) return;
    _updateChecked = true;

    final variant = kAppVersion.toUpperCase().contains('FR') ? 'FR' : 'EN';
    final info = await UpdateCheckService.check(
      currentVersion: kAppVersion,
      variant: variant,
    );
    if (info == null || !mounted) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Row(children: [
          Icon(Icons.system_update_rounded, color: AppColors.accent),
          SizedBox(width: 10),
          Expanded(
            child: Text('Mise à jour disponible',
                style: TextStyle(color: Colors.white, fontSize: 16)),
          ),
        ]),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Version actuelle : ${info.currentVersion}',
                style: const TextStyle(color: Colors.white54, fontSize: 13)),
            const SizedBox(height: 4),
            Text('Nouvelle version : ${info.latestVersion}',
                style: const TextStyle(color: Colors.white, fontSize: 14)),
            const SizedBox(height: 12),
            const Text(
              'Voulez-vous télécharger la mise à jour maintenant ?',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Plus tard'),
          ),
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              launchUrl(Uri.parse(info.releasePageUrl),
                  mode: LaunchMode.externalApplication);
            },
            child: const Text('Voir la release'),
          ),
          // Téléchargement + installation directement dans l'appli
          ElevatedButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              downloadAndInstallUpdate(context, info);
            },
            icon: const Icon(Icons.download_rounded, size: 16),
            label: const Text('Installer'),
          ),
        ],
      ),
    );
  }

  @override
  Future<bool> didPopRoute() async {
    if (_popLock) return true;
    _popLock = true;
    try {
      // Intercepte le bouton retour Android AVANT Flutter
      final drawerState = _scaffoldKey.currentState;
      if (drawerState != null && drawerState.isDrawerOpen) {
        drawerState.closeDrawer();
        return true;
      }
      if (TabBackHandler.handle(_index)) return true;

      // Navigator de l'onglet
      final nav = _navigatorKeys[_index].currentState;
      if (nav != null) {
        try {
          final didPop = await nav.maybePop();
          if (didPop) return true;
        } catch (_) {
          return true;
        }
      }
      drawerState?.openDrawer();
      return true;
    } catch (_) {
      return true;
    } finally {
      await Future.delayed(const Duration(milliseconds: 400));
      _popLock = false;
    }
  }

  Widget _buildScreen(int index) => Navigator(
    key: _navigatorKeys[index],
    onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => switch (index) {
      0 => const ConnectScreen(),
      1 => const VirtualPadScreen(),
      2 => RunningGameScreen(visible: _runningVisible),
      3 => const GamesScreen(),
      4 => const HistoryScreen(asTab: true),
      5 => const CaptureScreen(),
      6 => const SshTerminalScreen(),
      7 => const FileManagerScreen(),
      8 => const SystemScreen(),
      9 => const WineToolsScreen(),
      10 => const FoclabroctoolsScreen(),
      11 => const LinksScreen(),
      12 => const SettingsScreen(),
      _ => const MiniGamesScreen(),
    }),
  );

  void _goTo(int i) {
    // Ferme le clavier virtuel avant de changer d'onglet
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop();
    if (i == _index && i == _tabs.length - 1) {
      // Re-sélection de « Mini jeux » depuis le menu : revient à la liste.
      _navigatorKeys[i].currentState?.popUntil((r) => r.isFirst);
    }
    // Musique des mini-jeux : en pause hors de l'onglet, reprise au retour
    final mini = _tabs.length - 1;
    if (_index == mini && i != mini) QuizAudio.musicPause();
    if (_index != mini && i == mini) QuizAudio.musicResume();
    _runningVisible.value = i == 2;
    currentTabIndex.value = i;
    setState(() => _index = i);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final connected = state.isConnected;
    final reconnecting = state.isReconnecting;
    final accent = Theme.of(context).colorScheme.primary;
    if (connected) _bannerDismissed = false;
    // Pas de bannière dans les mini-jeux (pas besoin de Batocera), ni clavier ouvert, ni fermée
    final showBanner = !connected &&
        !_bannerDismissed &&
        _index != _tabs.length - 1 &&
        MediaQuery.of(context).viewInsets.bottom == 0;

    return Scaffold(
      key: _scaffoldKey,
      drawer: _buildDrawer(state, connected, accent),
      body: Stack(children: [
        Column(children: [
          // Onglets : la bannière (en dessous) gère elle-même la marge basse
          Expanded(
            // Builder : le MediaQuery doit venir de SOUS le Scaffold (qui a déjà
            // retiré la hauteur du clavier). Avec celui d'au-dessus, le clavier
            // était compté deux fois : la zone sous la recherche devenait vide.
            child: Builder(
              builder: (ctx) => MediaQuery.removePadding(
                context: ctx,
                removeBottom: showBanner,
                child: Stack(children: List.generate(_tabs.length, (i) => Offstage(
                  offstage: _index != i,
                  child: _buildScreen(i),
                ))),
              ),
            ),
          ),

          // ── Bannière reconnexion / déconnexion (sous le contenu, ne le masque plus) ──
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
            child: showBanner
                ? SafeArea(
                    top: false,
                    child: _ConnectionBanner(
                      color: reconnecting ? AppColors.warning : AppColors.danger,
                      reconnecting: reconnecting,
                      message: reconnecting ? 'Reconnexion en cours...' : 'Connexion perdue',
                      host: state.host,
                      onClose: () => setState(() => _bannerDismissed = true),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ]),

        // ── Bouton menu ──────────────────────────────────────────────────────────
        Positioned(
          top: MediaQuery.of(context).padding.top + 10,
          left: 12,
          child: Material(
            color: AppColors.surface.withValues(alpha: 0.92),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              side: const BorderSide(color: AppColors.borderStrong),
            ),
            elevation: 2,
            shadowColor: Colors.black,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _scaffoldKey.currentState?.openDrawer(),
              child: const SizedBox(
                width: 40, height: 40,
                child: Icon(Icons.menu_rounded, color: AppColors.textSecondary, size: 22),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  static const _sections = <(String, List<int>)>[
    ('Contrôle', [0, 1, 2]),
    ('Jeux & médias', [3, 4, 5]),
    ('Outils', [6, 7, 8, 9, 10]),
    ('Plus', [12, 11, 13]),
  ];

  Widget _buildDrawer(AppState state, bool connected, Color accent) {
    final statusColor = connected ? AppColors.success : AppColors.textMuted;
    final statusText = connected
        ? (state.ssh.host.isNotEmpty ? state.ssh.host : 'Connecté')
        : 'Non connecté';
    return Drawer(
      width: 288,
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // En-tête : logo + nom + état de connexion
          Container(
            margin: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: AppColors.border),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [accent.withValues(alpha: 0.16), AppColors.surface],
              ),
            ),
            child: Row(children: [
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.35), blurRadius: 16)],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: Image.asset('assets/icon.png', width: 44, height: 44),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Foclabroc Remote',
                      style: TextStyle(color: AppColors.text, fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: -0.2)),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Container(
                        width: 7, height: 7,
                        decoration: BoxDecoration(
                          color: statusColor,
                          shape: BoxShape.circle,
                          boxShadow: connected
                              ? [BoxShadow(color: statusColor.withValues(alpha: 0.6), blurRadius: 6)]
                              : null,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(statusText,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: statusColor, fontSize: 11.5, fontWeight: FontWeight.w600)),
                      ),
                    ]),
                  ),
                ]),
              ),
            ]),
          ),
          // Onglets groupés par section
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
              children: [
                for (final (title, items) in _sections) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 14, 10, 4),
                    child: Text(title.toUpperCase(),
                        style: const TextStyle(
                            color: AppColors.textMuted, fontSize: 10.5,
                            fontWeight: FontWeight.w700, letterSpacing: 1.4)),
                  ),
                  for (final i in items) _DrawerItem(
                    icon: _tabs[i].icon,
                    label: _tabs[i].label,
                    selected: _index == i,
                    accent: accent,
                    // « Jeu en cours » : seulement quand un jeu tourne
                    enabled: i != 2 || _index == 2 || context.watch<AppState>().gameRunning,
                    onTap: () => _goTo(i),
                  ),
                ],
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 14),
            child: Row(children: [
              const Icon(Icons.info_outline_rounded, size: 14, color: AppColors.textMuted),
              const SizedBox(width: 8),
              Text('v$kAppVersion',
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5, fontWeight: FontWeight.w500)),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Élément du menu latéral : pastille accentuée + barre à gauche si actif.
class _DrawerItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;
  final bool enabled;
  const _DrawerItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Material(
        color: selected ? accent.withValues(alpha: 0.13) : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.md),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Opacity(
            opacity: enabled ? 1 : 0.35,
            child: SizedBox(
            height: 44,
            child: Row(children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 3, height: selected ? 22 : 0,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)),
                ),
              ),
              const SizedBox(width: 11),
              Icon(icon, size: 20, color: selected ? accent : AppColors.textMuted),
              const SizedBox(width: 14),
              Expanded(
                child: Text(label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selected ? AppColors.text : AppColors.textSecondary,
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    )),
              ),
            ]),
          ),
          ),
        ),
      ),
    );
  }
}

/// Bannière flottante affichée quand la connexion SSH est perdue / en reprise.
class _ConnectionBanner extends StatelessWidget {
  final Color color;
  final bool reconnecting;
  final String message;
  final String host;
  final VoidCallback onClose;
  const _ConnectionBanner({
    required this.color,
    required this.reconnecting,
    required this.message,
    required this.host,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.10), AppColors.surfaceHigh),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: color.withValues(alpha: 0.40)),
        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 14, offset: Offset(0, 4))],
      ),
      child: Row(children: [
        Container(
          width: 28, height: 28,
          decoration: BoxDecoration(color: color.withValues(alpha: 0.16), shape: BoxShape.circle),
          alignment: Alignment.center,
          child: reconnecting
              ? SizedBox(
                  width: 14, height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.8, color: color),
                )
              : Icon(Icons.wifi_off_rounded, color: color, size: 15),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(message,
                style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w700)),
            if (host.isNotEmpty)
              Text(host,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: AppColors.textMuted, fontSize: 11.5)),
          ]),
        ),
        IconButton(
          onPressed: onClose,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.close_rounded, size: 18, color: AppColors.textMuted),
        ),
      ]),
    );
  }
}

class _TabInfo {
  final IconData icon;
  final String label;
  const _TabInfo({required this.icon, required this.label});
}
