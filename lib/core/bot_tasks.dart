import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'auth.dart';
import 'env.dart';

class BotTask {
  BotTask({
    required this.id,
    required this.goal,
    required this.status,
    required this.logs,
    this.result,
    this.previewHtml,
    this.createdAt,
    this.serverSide = false,
    this.conversationId,
  });

  final String id;
  final String goal;
  String status;
  final List<String> logs;
  String? result;
  String? previewHtml;
  final DateTime? createdAt;
  final bool serverSide;
  final String? conversationId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'goal': goal,
        'status': status,
        'logs': logs,
        'result': result,
        'previewHtml': previewHtml,
        'createdAt': (createdAt ?? DateTime.now()).toIso8601String(),
        'serverSide': serverSide,
        'conversationId': conversationId,
      };

  static BotTask fromJson(Map<String, dynamic> j) => BotTask(
        id: j['id'] as String? ?? const Uuid().v4(),
        goal: j['goal'] as String? ?? '',
        status: j['status'] as String? ?? 'queued',
        logs: (j['logs'] as List?)?.map((e) => e.toString()).toList() ?? [],
        result: j['result'] as String?,
        previewHtml: j['previewHtml'] as String?,
        createdAt: DateTime.tryParse(
            j['created_at'] as String? ?? j['createdAt'] as String? ?? ''),
        serverSide: j['serverSide'] == true,
        conversationId: j['conversation_id']?.toString() ??
            j['conversationId']?.toString(),
      );

  static BotTask fromServer(Map<String, dynamic> j) {
    final progress = j['progress'] is Map
        ? Map<String, dynamic>.from(j['progress'] as Map)
        : <String, dynamic>{};
    final stage = progress['stage']?.toString();
    final event = progress['event']?.toString();
    final error = j['error']?.toString();
    return BotTask(
      id: j['id']?.toString() ?? const Uuid().v4(),
      goal: progress['title']?.toString() ??
          j['title']?.toString() ??
          'JagX background task',
      status: j['status']?.toString() ?? 'queued',
      logs: [
        if (stage != null && stage.isNotEmpty) 'Stage: $stage',
        if (event != null && event.isNotEmpty) 'Latest event: $event',
        if (error != null && error.isNotEmpty) error,
      ],
      result: j['result']?.toString(),
      createdAt: j['created_at'] is num
          ? DateTime.fromMillisecondsSinceEpoch(
              ((j['created_at'] as num) * 1000).round(),
              isUtc: true,
            )
          : DateTime.tryParse(j['created_at']?.toString() ?? ''),
      serverSide: true,
      conversationId: j['conversation_id']?.toString() ??
          progress['conversation_id']?.toString(),
    );
  }
}

class BotTaskStore {
  static const _key = 'jx_bot_tasks';
  static final _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 25),
    receiveTimeout: const Duration(seconds: 40),
  ));

  /// Stable authenticated account ID used by legacy sandbox endpoints.
  /// Guest mode is deliberately labelled as guest rather than inventing an ID.
  static Future<String> userId() async => Auth.user?.id ?? 'guest';

  static String get _base {
    final b = Env.jagxApiBase.isEmpty
        ? 'https://jagx-ai-v2-api-git-main-jagxs-projects.vercel.app'
        : Env.jagxApiBase.replaceAll(RegExp(r'/+$'), '');
    return b;
  }

  static Map<String, dynamic> _headers() {
    final headers = <String, dynamic>{'Content-Type': 'application/json'};
    final token = Auth.session?.accessToken;
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  static Future<List<BotTask>> allLocal() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list
          .map((e) => BotTask.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> save(List<BotTask> tasks) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(tasks.map((t) => t.toJson()).toList()));
  }

  /// Submit to the authenticated server queue; the server owns the job identity.
  static Future<BotTask> enqueue(String goal) async {
    try {
      final res = await _dio.post(
        '$_base/api/jobs',
        options: Options(
          headers: _headers(),
          validateStatus: (s) => s != null && s < 500,
        ),
        data: {'message': goal, 'mode': 'loop'},
      );
      if (res.statusCode == 200 && res.data is Map &&
          (res.data as Map)['job'] is Map) {
        final task = BotTask.fromServer(
            Map<String, dynamic>.from((res.data as Map)['job'] as Map));
        final local = await allLocal();
        local.removeWhere((item) => item.id == task.id);
        local.insert(0, task);
        await save(local);
        return task;
      }
    } catch (_) {}

    final tasks = await allLocal();
    final task = BotTask(
      id: const Uuid().v4(),
      goal: goal,
      status: 'unavailable',
      logs: ['JagX background job service is unavailable or sign-in is required.'],
      createdAt: DateTime.now(),
    );
    tasks.insert(0, task);
    await save(tasks);
    return task;
  }

  static Future<BotTask?> refreshFromServer(String id) async {
    try {
      final res = await _dio.get(
        '$_base/api/jobs/$id',
        options: Options(
          headers: _headers(),
          validateStatus: (s) => s != null && s < 500,
        ),
      );
      if (res.statusCode == 200 && res.data is Map &&
          (res.data as Map)['job'] is Map) {
        final task = BotTask.fromServer(
            Map<String, dynamic>.from((res.data as Map)['job'] as Map));
        final local = await allLocal();
        final i = local.indexWhere((x) => x.id == task.id);
        if (i >= 0) {
          local[i] = task;
        } else {
          local.insert(0, task);
        }
        await save(local);
        return task;
      }
    } catch (_) {}
    return null;
  }

  static Future<List<BotTask>> all() async {
    try {
      final res = await _dio.get(
        '$_base/api/jobs',
        options: Options(
          headers: _headers(),
          validateStatus: (s) => s != null && s < 500,
        ),
      );
      if (res.statusCode == 200 && res.data is Map) {
        final list = (res.data as Map)['jobs'];
        if (list is List) {
          final remote = list
              .whereType<Map>()
              .map((e) => BotTask.fromServer(Map<String, dynamic>.from(e)))
              .toList();
          await save(remote);
          return remote;
        }
      }
    } catch (_) {}
    return allLocal();
  }

  static Future<BotTask?> control(String id, String action) async {
    try {
      final res = await _dio.post(
        '$_base/api/jobs/$id/control',
        options: Options(
          headers: _headers(),
          validateStatus: (s) => s != null && s < 500,
        ),
        data: {'action': action},
      );
      if (res.statusCode == 200 && res.data is Map &&
          (res.data as Map)['job'] is Map) {
        return BotTask.fromServer(
            Map<String, dynamic>.from((res.data as Map)['job'] as Map));
      }
    } catch (_) {}
    return null;
  }

  static Future<void> update(BotTask task) async {
    final tasks = await allLocal();
    final i = tasks.indexWhere((x) => x.id == task.id);
    if (i >= 0) {
      tasks[i] = task;
    } else {
      tasks.insert(0, task);
    }
    await save(tasks);
  }
}
