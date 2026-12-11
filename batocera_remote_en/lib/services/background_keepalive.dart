import 'package:flutter_foreground_task/flutter_foreground_task.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Keeps the app alive in the background: Android "foreground" service with a
// notification. Without it, Android freezes the app and cuts its network as
// soon as it goes to the background (SSH connection lost, transfer cut).
//
// Two independent reasons to keep it running:
//  • the connection to Batocera ("Stay connected in the background" option),
//    "connected device" type (no time limit);
//  • a long transfer (media caching), "data sync" type.
// Displayed texts are provided by the caller (FR / EN).
// ═══════════════════════════════════════════════════════════════════════════

class BackgroundKeepAlive {
  BackgroundKeepAlive._();
  static bool _running = false;
  static bool _conn = false; // connection kept
  static bool _transfer = false; // transfer running
  static String _connTitle = '', _connText = '';
  static DateTime _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<void> _queue = Future.value();

  // Calls are chained: never two starts / stops at the same time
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
      // Android 13+: the notification needs permission (the service still
      // runs if it is denied)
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

  /// Keeps (or not) the connection to Batocera in the background.
  static Future<void> holdConnection(bool on,
      {String channelName = '', String title = '', String text = ''}) {
    return _serial(() async {
      if (on) {
        _connTitle = title;
        _connText = text;
      }
      if (on == _conn) return;
      _conn = on;
      if (_transfer) return; // the transfer's service is already running; it takes over this role at the end
      if (on) {
        await _startService(const [ForegroundServiceTypes.connectedDevice], channelName, title, text);
      } else {
        await _stopService();
      }
    });
  }

  /// Start of a long transfer.
  static Future<void> start({required String channelName, required String title, required String text}) {
    return _serial(() async {
      _transfer = true;
      if (_running && _conn) {
        // Service already running for the connection: just change the notification
        try {
          await FlutterForegroundTask.updateService(notificationTitle: title, notificationText: text);
        } catch (_) {}
        return;
      }
      await _startService(const [ForegroundServiceTypes.dataSync], channelName, title, text);
    });
  }

  /// Updates the notification text (at most once per second).
  static void update(String text) {
    if (!_running) return;
    final now = DateTime.now();
    if (now.difference(_lastUpdate).inMilliseconds < 1000) return;
    _lastUpdate = now;
    FlutterForegroundTask.updateService(notificationText: text).ignore();
  }

  /// End of the transfer: the service stays active if the connection is kept.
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
