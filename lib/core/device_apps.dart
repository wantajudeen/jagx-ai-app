import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Local Android app launcher. Installed-app names stay on-device.
class DeviceApps {
  static const MethodChannel _channel =
      MethodChannel('com.jagx.jagxai/device_apps');

  static Future<List<Map<String, String>>> installedApps() async {
    try {
      final rows = await _channel.invokeListMethod<dynamic>('listApps');
      return (rows ?? const [])
          .whereType<Map>()
          .map((row) => {
                'name': (row['name'] ?? '').toString(),
                'packageName': (row['packageName'] ?? '').toString(),
              })
          .where((row) => row['name']!.isNotEmpty)
          .toList()
        ..sort((a, b) =>
            a['name']!.toLowerCase().compareTo(b['name']!.toLowerCase()));
    } on PlatformException {
      return [];
    } on MissingPluginException {
      return [];
    }
  }

  static Future<String> openApp(String requestedName) async {
    final query = requestedName.trim().toLowerCase();
    if (query.isEmpty) return 'Tell me which app to open.';
    final apps = await installedApps();
    if (apps.isEmpty) {
      return 'I could not read the installed-app list on this build. You can still open a website link.';
    }

    final exact = apps.where((a) => a['name']!.toLowerCase() == query);
    final matches = exact.isNotEmpty
        ? exact.toList()
        : apps.where((a) => a['name']!.toLowerCase().contains(query)).toList();
    if (matches.isEmpty) {
      return 'I could not find "$requestedName" among apps Android makes available to JagX AI.';
    }
    if (matches.length > 1) {
      return 'I found multiple matches: ${matches.take(6).map((a) => a['name']).join(', ')}. Say the full app name.';
    }
    try {
      final opened = await _channel.invokeMethod<bool>(
        'launchApp',
        {'packageName': matches.first['packageName']},
      );
      return opened == true
          ? 'Opening ${matches.first['name']}.'
          : 'Android could not launch ${matches.first['name']}.';
    } on PlatformException {
      return 'Android could not launch ${matches.first['name']}.';
    } on MissingPluginException {
      return 'App launching is not available in this build yet.';
    }
  }

  static Future<String> openLink(String value) async {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || !{'http', 'https'}.contains(uri.scheme)) {
      return 'Please provide a valid http or https link.';
    }
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    return ok ? 'Opening the link.' : 'Could not open that link on this phone.';
  }
}
