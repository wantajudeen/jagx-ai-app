import 'package:flutter/services.dart';

/// Reads Android notifications only after the user enables notification access.
/// Notification content stays on-device unless the user explicitly shares it.
class DeviceNotifications {
  static const MethodChannel _channel =
      MethodChannel('com.jagx.jagxai/device_apps');

  static Future<bool> get accessEnabled async {
    try {
      return await _channel.invokeMethod<bool>('notificationAccessEnabled') ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> openAccessSettings() async {
    await _channel.invokeMethod<void>('openNotificationAccessSettings');
  }

  static Future<List<Map<String, dynamic>>> list() async {
    final rows =
        await _channel.invokeListMethod<dynamic>('listNotifications');
    return (rows ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  static Future<bool> reply({
    required String key,
    required String text,
  }) async {
    try {
      return await _channel.invokeMethod<bool>(
            'replyToNotification',
            {'key': key, 'text': text},
          ) ??
          false;
    } on PlatformException {
      return false;
    }
  }
}
