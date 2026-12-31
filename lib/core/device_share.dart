import 'package:flutter/services.dart';

/// Receives user-shared text and links from Android's Sharesheet.
class DeviceShare {
  static const MethodChannel _channel =
      MethodChannel('com.jagx.jagxai/device_apps');

  static Future<Map<String, String>?> takeSharedContent() async {
    try {
      final value =
          await _channel.invokeMapMethod<String, dynamic>('takeSharedContent');
      if (value == null) return null;
      return value.map((key, item) => MapEntry(key, item?.toString() ?? ''));
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
