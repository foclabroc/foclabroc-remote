import 'package:flutter_foreground_task/flutter_foreground_task.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Garde l'appli active en arrière-plan : service Android « au premier plan »
// avec une notification. Sans lui, Android gèle l'appli et coupe son réseau
// dès qu'elle passe en arrière-plan (connexion SSH perdue, transfert coupé).
//
// Deux raisons de le garder actif, indépendantes :
//  • la connexion à la Batocera (option « Rester connecté en arrière-plan »),
//    type « appareil connecté » (pas de limite de durée) ;
//  • un long transfert (mise en cache des médias), type « synchro de données ».
// Les textes affichés sont fournis par l'appelant (FR / EN).
// ═══════════════════════════════════════════════════════════════════════════

class BackgroundKeepAlive {
  BackgroundKeepAlive._();
  static bool _running = false;
  static bool _conn = false; // connexion maintenue
  static bool _transfer = false; // transfert en cours
  static String _connTitle = '', _connText = '';
  static DateTime _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<void> _queue = Future.value();

  // Les appels sont enchaînés : jamais deux démarrages / arrêts en même temps
  static Future<void> _serial(Future<void> Function() f) => _queue = _queue.then((_) => f()).catchError((_) {});

  static void _init(String channelName) {
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'foc_transfer',
        channelName: channelName,
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(showNotification: false),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        allowWakeLock: true,
        allowWifiLock: true,
        allowAutoRestart: false,
        stopWithTask: true,
      ),
    );
  }

  static Future<void> _startService(
      List<ForegroundServiceTypes> types, String channelName, String title, String text) async {
    try {
      _init(channelName);
      // Android 13+ : la notification a besoin de l'autorisation (le service
      // tourne quand même si elle est refusée)
      if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (await FlutterForegroundTask.isRunningService) await FlutterForegroundTask.stopService();
      final r = await FlutterForegroundTask.startService(
        serviceId: 4711,
        serviceTypes: types,
        notificationTitle: title,
        notificationText: text,
      );
      _running = r is ServiceRequestSuccess;
    } catch (_) {
      _running = false;
    }
  }

  static Future<void> _stopService() async {
    _running = false;
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
  }

  /// Maintient (ou non) la connexion à la Batocera en arrière-plan.
  static Future<void> holdConnection(bool on,
      {String channelName = '', String title = '', String text = ''}) {
    return _serial(() async {
      if (on) {
        _connTitle = title;
        _connText = text;
      }
      if (on == _conn) return;
      _conn = on;
      if (_transfer) return; // le service du transfert tourne déjà ; il reprendra ce rôle à la fin
      if (on) {
        await _startService(const [ForegroundServiceTypes.connectedDevice], channelName, title, text);
      } else {
        await _stopService();
      }
    });
  }

  /// Début d'un long transfert.
  static Future<void> start({required String channelName, required String title, required String text}) {
    return _serial(() async {
      _transfer = true;
      if (_running && _conn) {
        // Service déjà actif pour la connexion : on change juste la notification
        try {
          await FlutterForegroundTask.updateService(notificationTitle: title, notificationText: text);
        } catch (_) {}
        return;
      }
      await _startService(const [ForegroundServiceTypes.dataSync], channelName, title, text);
    });
  }

  /// Met à jour le texte de la notification (au plus 1 fois par seconde).
  static void update(String text) {
    if (!_running) return;
    final now = DateTime.now();
    if (now.difference(_lastUpdate).inMilliseconds < 1000) return;
    _lastUpdate = now;
    FlutterForegroundTask.updateService(notificationText: text).ignore();
  }

  /// Fin du transfert : le service reste actif si la connexion est maintenue.
  static Future<void> stop() {
    return _serial(() async {
      if (!_transfer) return;
      _transfer = false;
      if (_conn && _running) {
        try {
          await FlutterForegroundTask.updateService(notificationTitle: _connTitle, notificationText: _connText);
        } catch (_) {}
        return;
      }
      await _stopService();
    });
  }
}
