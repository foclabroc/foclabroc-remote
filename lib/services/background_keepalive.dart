import 'package:flutter_foreground_task/flutter_foreground_task.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Garde l'appli active en arrière-plan pendant un long transfert (mise en
// cache des médias) : service Android « au premier plan » avec une
// notification de progression. Sans lui, Android suspend le réseau de l'appli
// dès qu'elle passe en arrière-plan et le transfert se coupe.
// Les textes affichés sont fournis par l'appelant (FR / EN).
// ═══════════════════════════════════════════════════════════════════════════

class BackgroundKeepAlive {
  BackgroundKeepAlive._();
  static bool _running = false;
  static DateTime _lastUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  static Future<void> start({required String channelName, required String title, required String text}) async {
    try {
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
      // Android 13+ : la notification a besoin de l'autorisation (le service
      // tourne quand même si elle est refusée)
      if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (await FlutterForegroundTask.isRunningService) await FlutterForegroundTask.stopService();
      final r = await FlutterForegroundTask.startService(
        serviceId: 4711,
        serviceTypes: const [ForegroundServiceTypes.dataSync],
        notificationTitle: title,
        notificationText: text,
      );
      _running = r is ServiceRequestSuccess;
    } catch (_) {
      _running = false;
    }
  }

  /// Met à jour le texte de la notification (au plus 1 fois par seconde).
  static void update(String text) {
    if (!_running) return;
    final now = DateTime.now();
    if (now.difference(_lastUpdate).inMilliseconds < 1000) return;
    _lastUpdate = now;
    FlutterForegroundTask.updateService(notificationText: text).ignore();
  }

  static Future<void> stop() async {
    if (!_running) return;
    _running = false;
    try {
      await FlutterForegroundTask.stopService();
    } catch (_) {}
  }
}
