import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/ssh_service.dart';
import '../services/ui_prefs.dart';
import '../services/background_keepalive.dart';
import '../services/pending_scrap_service.dart';
import '../services/metadata_service.dart';
import '../services/media_service.dart';
import '../services/machine_store.dart';
import '../services/media_server.dart';

enum ConnectionStatus { disconnected, connecting, connected, error }

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  final SshService _ssh = SshService();

  ConnectionStatus _status = ConnectionStatus.disconnected;
  String _errorMessage = '';
  String _host = '';
  int _port = 22;
  String _username = 'root';
  String _password = 'linux';
  int _volume = 50;
  String _systemInfo = '';
  List<Map<String, String>> _roms = [];
  bool _loadingRoms = false;
  List<String> _recentHosts = []; // format: 'name::ip' or just 'ip'
  Timer? _watchdog; // surveille la connexion en continu
  // Déconnexion demandée par l'utilisateur : le watchdog ne reconnecte pas.
  bool _userDisconnected = false;
  // Reconnexions ratées d'affilée → espacement progressif des essais.
  int _failedReconnects = 0;
  DateTime _nextRetry = DateTime.fromMillisecondsSinceEpoch(0);

  // Flag pour signaler qu'un launch de jeu est en cours via l'app.
  // Utilisé par running_game_screen pour différer la finalisation des scraps
  // pending et éviter que reloadgames n'interrompe le launch.
  bool _isLaunchingGame = false;
  Timer? _launchClearTimer;
  bool get isLaunchingGame => _isLaunchingGame;

  /// Marque qu'un launch est en cours. Le flag se clear automatiquement
  /// après [holdMs] (défaut 8s) — assez de temps pour qu'ES démarre l'émulateur
  /// et que le polling /runningGame détecte le nouveau jeu (qui clear aussi).
  void markLaunchingGame({int holdMs = 8000}) {
    _launchClearTimer?.cancel();
    _isLaunchingGame = true;
    notifyListeners();
    _launchClearTimer = Timer(Duration(milliseconds: holdMs), () {
      _isLaunchingGame = false;
      notifyListeners();
    });
  }

  /// Clear immédiat (utilisé quand on détecte que le nouveau jeu tourne).
  void clearLaunchingGame() {
    if (!_isLaunchingGame) return;
    _launchClearTimer?.cancel();
    _isLaunchingGame = false;
    notifyListeners();
  }

  // Un jeu tourne sur Batocera (mis à jour par l'onglet Jeu en cours, toutes les 5 s)
  bool _gameRunning = false;
  bool get gameRunning => _gameRunning && isConnected;
  void setGameRunning(bool v) {
    if (v == _gameRunning) return;
    _gameRunning = v;
    notifyListeners();
  }

  ConnectionStatus get status => _status;
  String get errorMessage => _errorMessage;
  bool get isConnected => _status == ConnectionStatus.connected;
  bool get isReconnecting => _status == ConnectionStatus.connecting && _host.isNotEmpty;
  String get host => _host;
  int get port => _port;
  String get username => _username;
  String get password => _password;
  int get volume => _volume;
  String get systemInfo => _systemInfo;
  List<Map<String, String>> get roms => _roms;
  bool get loadingRoms => _loadingRoms;
  List<String> get recentHosts => _recentHosts;
  SshService get ssh => _ssh;

  PendingScrapService? _pendingService;
  PendingScrapService get pendingService =>
      _pendingService ??= PendingScrapService(_ssh);

  MetadataService? _metadataService;
  MetadataService get metadataService =>
      _metadataService ??= MetadataService(_ssh);

  MediaService? _mediaService;
  MediaService get mediaService =>
      _mediaService ??= MediaService(_ssh);

  AppState() {
    MachineStore.init();
    _loadPrefs();
    WidgetsBinding.instance.addObserver(this);
    _startWatchdog();
    addListener(_syncBackground);
    UiPrefs.backgroundConnection.addListener(_syncBackground);
  }

  // Rester connecté en arrière-plan : service Android avec notification tant
  // que l'appli est connectée (ou se reconnecte) et que l'option est active.
  bool _bgHeld = false;
  void _syncBackground() {
    final want = UiPrefs.backgroundConnection.value &&
        _host.isNotEmpty &&
        !_userDisconnected &&
        // une fois actif, il le reste pendant les reconnexions (pas de va-et-vient)
        (isConnected || (_bgHeld && _status != ConnectionStatus.error));
    if (want == _bgHeld) return;
    _bgHeld = want;
    BackgroundKeepAlive.holdConnection(want,
        channelName: 'Connexion', title: 'Connecté à Batocera', text: 'Foclabroc Remote reste connecté en arrière-plan ($_host)');
  }

  @override
  void dispose() {
    UiPrefs.backgroundConnection.removeListener(_syncBackground);
    _watchdog?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // ── Watchdog : vérifie la connexion toutes les 5s ────────────────────────
  void _startWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (_host.isEmpty) return;
      if (_status == ConnectionStatus.connecting) return; // déjà en cours
      if (_userDisconnected) return; // déconnexion volontaire
      // Échec d'une connexion manuelle (identifiants, IP) : on attend l'utilisateur
      if (_status == ConnectionStatus.error) return;

      if (_status == ConnectionStatus.connected && _ssh.isConnected) {
        _failedReconnects = 0;
        return;
      }
      // Connexion perdue (ou reconnexion précédente ratée) : on réessaie,
      // de plus en plus espacé (5 s, 10 s, 20 s puis 40 s).
      if (DateTime.now().isBefore(_nextRetry)) return;
      await _silentReconnect();
      if (_status == ConnectionStatus.connected) {
        _failedReconnects = 0;
      } else {
        _failedReconnects++;
        final wait = (5 << (_failedReconnects.clamp(1, 4) - 1)).clamp(5, 60);
        _nextRetry = DateTime.now().add(Duration(seconds: wait));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Au retour au premier plan : toujours vérifier même si on croit être connecté
      if (_host.isNotEmpty && !_userDisconnected && _status != ConnectionStatus.connecting) {
        _checkAndReconnect();
      }
    } else if (state == AppLifecycleState.paused) {
      if (_status == ConnectionStatus.connected) {
        _ssh.execute('echo bg').catchError((_) => '');
      }
    }
  }

  // Ping rapide pour vérifier si la connexion est vivante
  Future<void> _checkAndReconnect() async {
    if (_status == ConnectionStatus.connecting) return;
    bool alive = false;
    try {
      await _ssh.execute('echo ok').timeout(const Duration(seconds: 3));
      alive = true;
    } catch (_) {}
    if (!alive) {
      await _silentReconnect();
    }
  }

  /// Vérifie que la connexion SSH est vivante (ping rapide), et reconnecte
  /// si nécessaire. Retourne `true` si la connexion est OK à la fin de
  /// l'appel. Utilisé avant les opérations SFTP longues qui peuvent suivre
  /// un retour de background où la session a pu être tuée par timeout.
  Future<bool> ensureConnected() async {
    if (_host.isEmpty || _userDisconnected) return false;
    await _checkAndReconnect();
    return _status == ConnectionStatus.connected && _ssh.isConnected;
  }

  Future<void> _silentReconnect() async {
    if (_host.isEmpty) return;
    if (_status == ConnectionStatus.connecting) return;

    // Passe en "connecting" pour afficher la bannière
    _status = ConnectionStatus.connecting;
    notifyListeners();

    // Déconnecte proprement l'ancienne session
    MediaServer.instance.invalidate();
    try { await _ssh.disconnect(); } catch (_) {}

    // Tente de reconnecter
    try {
      final ok = await _ssh.connect(
        host: _host,
        port: _port,
        username: _username,
        password: _password,
      );
      if (ok) {
        await _registerMachine().timeout(const Duration(seconds: 8), onTimeout: () {});
        _status = ConnectionStatus.connected;
        _startMediaServerSoon();
        notifyListeners();
        await refreshSystemInfo();
        await refreshVolume();
      } else {
        _status = ConnectionStatus.disconnected;
        notifyListeners();
      }
    } catch (_) {
      _status = ConnectionStatus.disconnected;
      notifyListeners();
    }
  }



  /// Identifie la Batocera connectée : ses données (cache, bibliothèque,
  /// historique…) sont rangées à part de celles des autres machines.
  /// Serveur HTTP temporaire (transferts rapides), lancé un peu après la
  /// connexion pour ne pas ralentir les premières commandes.
  void _startMediaServerSoon() {
    Future.delayed(const Duration(seconds: 2), () {
      if (_status == ConnectionStatus.connected && _ssh.isConnected) MediaServer.instance.start(_ssh);
    });
  }

  Future<void> _registerMachine() async {
    try {
      final id = await MachineStore.resolveId(_ssh);
      if (id == null) return;
      final entry = _recentHosts.firstWhere((e) => _extractIp(e) == _host, orElse: () => '');
      await MachineStore.setConnected(id, name: _extractName(entry), host: _host);
    } catch (_) {}
  }

  /// Hors ligne : choisit la machine dont on affiche les données.
  Future<void> selectOfflineMachine(String id) async {
    await MachineStore.setOffline(id);
    notifyListeners();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    _host = prefs.getString('host') ?? '';
    _port = prefs.getInt('port') ?? 22;
    _username = prefs.getString('username') ?? 'root';
    _password = prefs.getString('password') ?? 'linux';
    _recentHosts = prefs.getStringList('recent_hosts') ?? [];
    notifyListeners();

    // Connexion automatique si on a une adresse sauvegardée
    if (_host.isNotEmpty) {
      _autoConnect();
    }
  }

  Future<void> _autoConnect() async {
    if (_status == ConnectionStatus.connecting || _status == ConnectionStatus.connected) return;
    MediaServer.instance.invalidate();
    _status = ConnectionStatus.connecting;
    notifyListeners();
    try {
      final ok = await _ssh.connect(
        host: _host,
        port: _port,
        username: _username,
        password: _password,
      );
      if (ok) await _registerMachine().timeout(const Duration(seconds: 8), onTimeout: () {});
      _status = ok ? ConnectionStatus.connected : ConnectionStatus.disconnected;
      if (ok) _startMediaServerSoon();
      if (ok) {
        await refreshSystemInfo();
        await refreshVolume();
      }
    } catch (_) {
      _status = ConnectionStatus.disconnected;
    }
    notifyListeners();
  }

  Future<void> _savePrefs({String name = ''}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('host', _host);
    await prefs.setInt('port', _port);
    await prefs.setString('username', _username);
    await prefs.setString('password', _password);
    final existing = _recentHosts.firstWhere(
      (e) => _extractIp(e) == _host, orElse: () => '');
    final entryName = name.trim().isNotEmpty ? name.trim()
        : existing.isNotEmpty ? _extractName(existing) : '';
    final newEntry = entryName.isNotEmpty ? '$entryName::$_host' : _host;
    _recentHosts = [newEntry, ..._recentHosts.where((e) => _extractIp(e) != _host)].take(5).toList();
    await prefs.setStringList('recent_hosts', _recentHosts);
  }

  String _extractIp(String entry) => entry.contains('::') ? entry.split('::')[1] : entry;
  String _extractName(String entry) => entry.contains('::') ? entry.split('::')[0] : '';

  String recentHostIp(String entry) => _extractIp(entry);
  String recentHostName(String entry) => _extractName(entry);

  Future<void> renameRecentHost(String entry, String newName) async {
    final ip = _extractIp(entry);
    final newEntry = newName.trim().isEmpty ? ip : '${newName.trim()}::$ip';
    _recentHosts = _recentHosts.map((e) => _extractIp(e) == ip ? newEntry : e).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('recent_hosts', _recentHosts);
    notifyListeners();
  }

  Future<void> removeRecentHost(String entry) async {
    _recentHosts = _recentHosts.where((e) => e != entry).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('recent_hosts', _recentHosts);
    notifyListeners();
  }

  Future<void> clearRecentHosts() async {
    _recentHosts = [];
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('recent_hosts');
    notifyListeners();
  }

  Future<void> connect({
    required String host,
    required int port,
    required String username,
    required String password,
    String name = '',
  }) async {
    _userDisconnected = false;
    _failedReconnects = 0;
    _host = host;
    _port = port;
    _username = username;
    _password = password;
    _status = ConnectionStatus.connecting;
    _errorMessage = '';
    notifyListeners();

    // Ferme l'éventuelle session précédente (autre machine)
    MediaServer.instance.invalidate();
    try { await _ssh.disconnect(); } catch (_) {}

    final ok = await _ssh.connect(
      host: host,
      port: port,
      username: username,
      password: password,
    );

    if (ok) {
      await _savePrefs(name: name);
      await _registerMachine().timeout(const Duration(seconds: 8), onTimeout: () {});
      _status = ConnectionStatus.connected;
      _startMediaServerSoon();
      await refreshSystemInfo();
      await refreshVolume();
    } else {
      _status = ConnectionStatus.error;
      _errorMessage = 'Impossible de se connecter à $host:$port';
    }
    notifyListeners();
  }

  Future<void> disconnect() async {
    _userDisconnected = true;
    await MediaServer.instance.stop();
    await _ssh.disconnect();
    _status = ConnectionStatus.disconnected;
    _roms = [];
    _systemInfo = '';
    notifyListeners();
  }

  Future<void> refreshSystemInfo() async {
    try {
      _systemInfo = await _ssh.getSystemInfo();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> refreshVolume() async {
    try {
      _volume = await _ssh.getVolume();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setVolume(int v) async {
    _volume = v;
    notifyListeners();
    try {
      await _ssh.setVolume(v);
    } catch (_) {}
  }

  Future<void> loadRoms() async {
    _loadingRoms = true;
    notifyListeners();
    try {
      _roms = await _ssh.listRoms();
    } catch (_) {
      _roms = [];
    }
    _loadingRoms = false;
    notifyListeners();
  }
}
