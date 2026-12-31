import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'auth.dart';
import 'bot_tasks.dart';
import 'env.dart';

@pragma('vm:entry-point')
void jagxBackgroundTaskCallback() {
  FlutterForegroundTask.setTaskHandler(JagxBackgroundTaskHandler());
}

/// A visible Android foreground service. AI work stays on JagX's server;
/// this service monitors the job and forwards user pause/stop actions.
class JagxBackgroundTaskService {
  static bool _initialized = false;
  static bool _communicationPortInitialized = false;

  static void initialize() {
    if (_initialized) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'jagx_background_tasks',
        channelName: 'JagX AI background tasks',
        channelDescription: 'Shows active JagX AI work and its pause/stop controls.',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(15000),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        allowWakeLock: false,
        allowWifiLock: false,
      ),
    );
    _initialized = true;
  }

  static Future<bool> start({required BotTask task, required String accessToken}) async {
    if (!Platform.isAndroid || accessToken.isEmpty) return false;
    try {
      if (!_communicationPortInitialized) {
        FlutterForegroundTask.initCommunicationPort();
        _communicationPortInitialized = true;
      }
      initialize();
    final permission = await FlutterForegroundTask.checkNotificationPermission();
    if (permission != NotificationPermission.granted) {
      final requested = await FlutterForegroundTask.requestNotificationPermission();
      if (requested != NotificationPermission.granted) return false;
    }
    final session = Auth.session;
    await FlutterForegroundTask.saveData(key: 'jx_fg_job_id', value: task.id);
    await FlutterForegroundTask.saveData(key: 'jx_fg_job_goal', value: task.goal);
    await FlutterForegroundTask.saveData(key: 'jx_fg_api_base', value: Env.jagxApiBase);
    await FlutterForegroundTask.saveData(key: 'jx_fg_access_token', value: accessToken);
    await FlutterForegroundTask.saveData(key: 'jx_fg_refresh_token', value: session?.refreshToken ?? '');
    await FlutterForegroundTask.saveData(key: 'jx_fg_supabase_url', value: Env.supabaseUrl);
    await FlutterForegroundTask.saveData(key: 'jx_fg_supabase_anon', value: Env.supabaseAnonKey);

    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.restartService();
      return true;
    }
    final result = await FlutterForegroundTask.startService(
      serviceId: 241,
      serviceTypes: [ForegroundServiceTypes.dataSync],
      notificationTitle: 'JagX AI is working',
      notificationText: 'Working in background · controls available',
      notificationButtons: const [
        NotificationButton(id: 'pause', text: 'Pause'),
        NotificationButton(id: 'stop', text: 'Stop'),
      ],
      notificationInitialRoute: '/',
      callback: jagxBackgroundTaskCallback,
    );
    return result is ServiceRequestSuccess;
    } catch (_) {
      return false;
    }
  }

  static Future<void> pauseDisplay() async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.updateService(
        notificationTitle: 'JagX AI task paused',
        notificationText: 'Paused by you',
        notificationButtons: const [
          NotificationButton(id: 'resume', text: 'Resume'),
          NotificationButton(id: 'stop', text: 'Stop'),
        ],
      );
    }
  }

  static Future<void> resume({required BotTask task, required String accessToken}) async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.updateService(
        notificationTitle: 'JagX AI is working',
        notificationText: 'Working in background · controls available',
        notificationButtons: const [
          NotificationButton(id: 'pause', text: 'Pause'),
          NotificationButton(id: 'stop', text: 'Stop'),
        ],
      );
    } else {
      await start(task: task, accessToken: accessToken);
    }
  }

  static Future<void> stop() async {
    if (await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.stopService();
    }
  }
}

class JagxBackgroundTaskHandler extends TaskHandler {
  String _base = '';
  String _jobId = '';
  String _goal = 'JagX background task';
  String _accessToken = '';
  String _refreshToken = '';
  String _supabaseUrl = '';
  String _anonKey = '';
  bool _paused = false;
  bool _busy = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    _jobId = await FlutterForegroundTask.getData(key: 'jx_fg_job_id') as String? ?? '';
    _goal = await FlutterForegroundTask.getData(key: 'jx_fg_job_goal') as String? ?? 'JagX background task';
    _base = await FlutterForegroundTask.getData(key: 'jx_fg_api_base') as String? ?? '';
    _accessToken = await FlutterForegroundTask.getData(key: 'jx_fg_access_token') as String? ?? '';
    _refreshToken = await FlutterForegroundTask.getData(key: 'jx_fg_refresh_token') as String? ?? '';
    _supabaseUrl = await FlutterForegroundTask.getData(key: 'jx_fg_supabase_url') as String? ?? '';
    _anonKey = await FlutterForegroundTask.getData(key: 'jx_fg_supabase_anon') as String? ?? '';
    await _refresh();
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    if (!_paused) unawaited(_refresh());
  }

  @override
  void onReceiveData(Object data) {
    if (data == 'pause') unawaited(_control('pause'));
    if (data == 'resume') unawaited(_control('resume'));
    if (data == 'stop') unawaited(_control('cancel'));
  }

  @override
  void onNotificationButtonPressed(String id) {
    if (id == 'pause') unawaited(_control('pause'));
    if (id == 'resume') unawaited(_control('resume'));
    if (id == 'stop') unawaited(_control('cancel'));
  }

  Future<Map<String, dynamic>?> _request(String method, String path, {Map<String, dynamic>? body}) async {
    Future<Map<String, dynamic>?> send() async {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
      try {
        final request = method == 'POST'
            ? await client.postUrl(Uri.parse('$_base$path'))
            : await client.getUrl(Uri.parse('$_base$path'));
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_accessToken');
        request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        if (body != null) request.write(jsonEncode(body));
        final response = await request.close().timeout(const Duration(seconds: 18));
        final raw = await response.transform(utf8.decoder).join();
        if (response.statusCode == 401) return {'_unauthorized': true};
        if (response.statusCode < 200 || response.statusCode >= 300) return null;
        final decoded = jsonDecode(raw);
        return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
      } catch (_) {
        return null;
      } finally {
        client.close(force: true);
      }
    }

    var result = await send();
    if (result?['_unauthorized'] == true && await _refreshSession()) result = await send();
    return result;
  }

  Future<bool> _refreshSession() async {
    if (_refreshToken.isEmpty || _supabaseUrl.isEmpty || _anonKey.isEmpty) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.postUrl(Uri.parse('$_supabaseUrl/auth/v1/token?grant_type=refresh_token'));
      request.headers.set('apikey', _anonKey);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.write(jsonEncode({'refresh_token': _refreshToken}));
      final response = await request.close().timeout(const Duration(seconds: 18));
      if (response.statusCode < 200 || response.statusCode >= 300) return false;
      final decoded = jsonDecode(await response.transform(utf8.decoder).join());
      if (decoded is! Map) return false;
      _accessToken = decoded['access_token']?.toString() ?? '';
      _refreshToken = decoded['refresh_token']?.toString() ?? _refreshToken;
      if (_accessToken.isEmpty) return false;
      await FlutterForegroundTask.saveData(key: 'jx_fg_access_token', value: _accessToken);
      await FlutterForegroundTask.saveData(key: 'jx_fg_refresh_token', value: _refreshToken);
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _refresh() async {
    if (_busy || _jobId.isEmpty || _base.isEmpty || _accessToken.isEmpty) return;
    _busy = true;
    try {
      final data = await _request('GET', '/api/jobs/$_jobId');
      final job = data?['job'];
      if (job is! Map) {
        await FlutterForegroundTask.updateService(
          notificationTitle: 'JagX AI task needs attention',
          notificationText: 'Open JagX AI to refresh task status.',
          notificationButtons: const [NotificationButton(id: 'stop', text: 'Stop')],
        );
        return;
      }
      final status = job['status']?.toString() ?? 'running';
      final text = (_paused || status == 'paused')
          ? 'Paused by you · Resume or Stop'
          : 'Working in background · controls available';
      if (status == 'paused') {
        _paused = true;
        await _showPaused(text);
      } else if (['done', 'completed', 'failed', 'cancelled', 'interrupted'].contains(status)) {
        await FlutterForegroundTask.updateService(
          notificationTitle: 'JagX AI task ' + status,
          notificationText: 'Task finished. Open JagX AI for details.',
          notificationButtons: const [],
        );
        Timer(const Duration(seconds: 7), () => FlutterForegroundTask.stopService());
      } else {
        _paused = false;
        await _showRunning(text);
      }
      FlutterForegroundTask.sendDataToMain({'jobId': _jobId, 'status': status});
    } finally {
      _busy = false;
    }
  }

  Future<void> _control(String action) async {
    if (_jobId.isEmpty) return;
    final data = await _request('POST', '/api/jobs/$_jobId/control', body: {'action': action});
    if (data?['job'] is! Map) {
      await FlutterForegroundTask.updateService(
        notificationTitle: 'JagX AI task control unavailable',
        notificationText: 'Open JagX AI and retry the action.',
      );
      return;
    }
    if (action == 'pause') {
      _paused = true;
      await _showPaused('Paused by you · Resume or Stop');
    } else if (action == 'resume') {
      _paused = false;
      await _showRunning('Working in background · controls available');
    } else if (action == 'cancel') {
      await FlutterForegroundTask.updateService(
        notificationTitle: 'JagX AI task stopped',
        notificationText: 'Task stopped. Open JagX AI for details.',
        notificationButtons: const [],
      );
      Timer(const Duration(seconds: 2), () => FlutterForegroundTask.stopService());
    }
  }

  Future<void> _showRunning(String text) async {
    await FlutterForegroundTask.updateService(
      notificationTitle: 'JagX AI is working',
      notificationText: text,
      notificationButtons: const [
        NotificationButton(id: 'pause', text: 'Pause'),
        NotificationButton(id: 'stop', text: 'Stop'),
      ],
    );
  }

  Future<void> _showPaused(String text) async {
    await FlutterForegroundTask.updateService(
      notificationTitle: 'JagX AI task paused',
      notificationText: text,
      notificationButtons: const [
        NotificationButton(id: 'resume', text: 'Resume'),
        NotificationButton(id: 'stop', text: 'Stop'),
      ],
    );
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}
