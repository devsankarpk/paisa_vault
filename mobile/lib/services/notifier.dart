/// Id of the "What was this?" notification. Tapping it opens the question screen.
const askNotificationId = 7001;

/// Payload carried by a notification that should open the question screen.
const askNotificationPayload = 'ask';

/// Shows a notification on the phone. Everything is local; nothing is sent anywhere.
abstract class AlertNotifier {
  /// Asks for notification permission if not asked yet. Returns whether it is allowed.
  Future<bool> requestPermission();

  /// [id] replaces an earlier notification with the same id.
  Future<void> show({
    required int id,
    required String title,
    required String body,
  });

  /// Shows a notification at [at], even when the app is closed. [id] replaces an earlier
  /// notification with the same id.
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime at,
  });

  /// Removes a shown or scheduled notification.
  Future<void> cancel(int id);
}

/// Does nothing. Used where no real notifier is set up (tests, unsupported platforms).
class SilentAlertNotifier implements AlertNotifier {
  const SilentAlertNotifier();
  @override
  Future<bool> requestPermission() async => false;
  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
  }) async {}

  @override
  Future<void> schedule({
    required int id,
    required String title,
    required String body,
    required DateTime at,
  }) async {}

  @override
  Future<void> cancel(int id) async {}
}
