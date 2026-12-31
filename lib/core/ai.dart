import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'agents.dart';
import 'auth.dart';
import 'connectors_store.dart';
import 'env.dart';

class Ai {
  static final _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 45),
    receiveTimeout: const Duration(seconds: 120),
    sendTimeout: const Duration(seconds: 45),
  ));

  static const _baseSystem = '''
You are JagX AI by JagX and JRILICENSE.
Write clearly and naturally, with useful detail matched to the user's task.
Do not fabricate facts, sources, tool execution, generated files, or capabilities.
Distinguish verified facts from estimates and uncertainty.
Name model or service providers accurately when relevant; JagX AI is the product, and it may use external providers.
Reply in the user's language when practical.
When TOOL RESULT is provided, treat it as evidence and explain limitations if it is incomplete.
''';

  static const _orModels = [
    'openai/gpt-oss-20b:free',
    'google/gemma-3n-e4b-it:free',
    'qwen/qwen3-8b:free',
    'mistralai/mistral-small-3.1-24b-instruct:free',
    'openrouter/auto',
  ];

  static String get _base {
    final b = Env.jagxApiBase.isEmpty
        ? 'https://jagx-ai-v2.onrender.com'
        : Env.jagxApiBase.replaceAll(RegExp(r'/+$'), '');
    return b;
  }

  static String cleanOutput(String text) {
    var t = text;
    t = t.replaceAllMapped(
        RegExp(r'\*\*([^*]+)\*\*'), (m) => m.group(1) ?? '');
    t = t.replaceAllMapped(
        RegExp(r'(?<![\w*])\*([^*\n]+)\*(?![\w*])'), (m) => m.group(1) ?? '');
    t = t.replaceAllMapped(RegExp(r'^#{1,6}\s+', multiLine: true), (m) => '');
    return t.trim();
  }

  /// Run connected connectors / free tools, return context string or null.
  static Future<String?> runTools(String userText) async {
    final connectors = await ConnectorsStore.enabled();
    final headers = <String, dynamic>{'Content-Type': 'application/json'};
    // The mobile client must never carry a server API key. Private tool access
    // is provided by the authenticated backend, not by a key embedded in an APK.

    // Prefer backend MCP proxy when deployed
    try {
      final res = await _dio.post(
        '$_base/mcp/run',
        options: Options(
          headers: headers,
          validateStatus: (s) => s != null && s < 500,
          receiveTimeout: const Duration(seconds: 40),
        ),
        data: {
          'message': userText,
          'connectors': connectors,
        },
      );
      if (res.statusCode == 200 && res.data is Map) {
        final data = res.data as Map;
        if (data['ok'] == true && (data['text']?.toString().isNotEmpty ?? false)) {
          return data['text'].toString();
        }
      }
    } catch (_) {}

    // Fallback: existing free endpoints on live backend
    final lower = userText.toLowerCase();
    final ids = connectors.map((c) => c['id']?.toString() ?? '').toSet();
    final any = ids.isEmpty; // if none connected, still allow built-ins lightly

    try {
      if ((any || ids.contains('jagx_news')) &&
          RegExp(r'\b(news|headline|breaking)\b').hasMatch(lower)) {
        final topic = ['nigeria', 'africa', 'world', 'tech']
            .firstWhere((w) => lower.contains(w), orElse: () => '');
        final r = await _dio.get(
          '$_base/news',
          queryParameters: {if (topic.isNotEmpty) 'topic': topic},
          options: Options(headers: headers, validateStatus: (s) => s != null && s < 500),
        );
        if (r.statusCode == 200 && r.data is Map && r.data['news'] != null) {
          return r.data['news'].toString();
        }
      }
      if ((any || ids.contains('jagx_weather') || ids.contains('jagx_maps')) &&
          RegExp(r'\b(weather|temperature|forecast)\b').hasMatch(lower)) {
        final place = userText
            .replaceAll(RegExp(r'.*\b(in|for|at)\s+', caseSensitive: false), '')
            .trim();
        final r = await _dio.get(
          '$_base/weather',
          queryParameters: {'place': place.isEmpty ? 'Lagos' : place},
          options: Options(headers: headers, validateStatus: (s) => s != null && s < 500),
        );
        if (r.statusCode == 200 && r.data is Map && r.data['result'] != null) {
          return r.data['result'].toString();
        }
      }
      if ((any || ids.contains('jagx_maps')) &&
          RegExp(r'\b(where is|map of|locate|geocode)\b').hasMatch(lower)) {
        final q = userText
            .replaceAll(
                RegExp(r'.*\b(where is|map of|locate|geocode)\s+',
                    caseSensitive: false),
                '')
            .trim();
        final r = await _dio.get(
          '$_base/geo',
          queryParameters: {'q': q.isEmpty ? userText : q},
          options: Options(headers: headers, validateStatus: (s) => s != null && s < 500),
        );
        if (r.statusCode == 200 && r.data is Map && r.data['result'] != null) {
          return r.data['result'].toString();
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<String> chat({
    required String modelId,
    required List<Map<String, String>> messages,
    String? agentId,
  }) async {
    final lastUser = messages.reversed.firstWhere(
      (m) => m['role'] == 'user',
      orElse: () => <String, String>{},
    );
    final userText = (lastUser['content'] ?? '').toString().trim();

    // Tool pass (connectors + free JagX tools)
    String? toolCtx;
    if (userText.isNotEmpty) {
      toolCtx = await runTools(userText);
    }

    final enriched = List<Map<String, String>>.from(messages);
    if (toolCtx != null && toolCtx.isNotEmpty && enriched.isNotEmpty) {
      final last = Map<String, String>.from(enriched.last);
      if (last['role'] == 'user') {
        last['content'] =
            '${last['content']}\n\n[TOOL RESULT — use this data]\n$toolCtx';
        enriched[enriched.length - 1] = last;
      }
    }

    if (agentId != null) {
      final orFirst = await _agentOpenRouter(agentId, enriched);
      if (orFirst != null) return cleanOutput(orFirst);
    }

    final jagx = await _jagxChat(messages: enriched, modelId: modelId);
    if (jagx != null && jagx.trim().isNotEmpty) return cleanOutput(jagx);

    // If tools returned data but model failed, still show tool result
    if (toolCtx != null && toolCtx.trim().isNotEmpty) {
      return cleanOutput(toolCtx);
    }

    final key = Env.openRouterKey.trim();
    if (key.isNotEmpty) {
      var system = _baseSystem;
      if (agentId != null) {
        final a = Agents.byId(agentId);
        system =
            '$_baseSystem\n\nActive agent: ${a.name} (${a.role}).\n${a.systemHint}';
      }
      final or = await _openRouter(
        key: key,
        system: system,
        messages: enriched,
        preferModel: agentId != null ? Agents.byId(agentId).openRouterModel : null,
      );
      if (or != null) return cleanOutput(or);
    }

    return _localFallback(messages);
  }

  static Future<String> agentChat({
    required String agentId,
    required List<Map<String, String>> messages,
  }) async {
    return chat(modelId: 'forge', messages: messages, agentId: agentId);
  }

  static Future<String> multiAgentRun({
    required String goal,
    required void Function(String log) onLog,
    String? webContext,
  }) async {
    final tool = await runTools(goal);
    final ctx = [
      goal,
      if (webContext != null && webContext.isNotEmpty) 'WEB CONTEXT:\n$webContext',
      if (tool != null && tool.isNotEmpty) 'TOOL RESULT:\n$tool',
    ].join('\n\n');

    onLog('Nimbus engaged · multi-agent');
    onLog('Atlas planning…');
    final plan = await agentChat(
      agentId: 'atlas',
      messages: [
        {'role': 'user', 'content': 'Plan only for this goal:\n$ctx'}
      ],
    );

    onLog('Nova coding pass…');
    final code = await agentChat(
      agentId: 'nova',
      messages: [
        {
          'role': 'user',
          'content':
              'Goal:\n$ctx\n\nPlan:\n$plan\n\nIf code is needed, write it. If not, say none.'
        }
      ],
    );

    onLog('Mira research pass…');
    final research = await agentChat(
      agentId: 'mira',
      messages: [
        {
          'role': 'user',
          'content': 'Goal:\n$ctx\n\nPlan:\n$plan\n\nSummarize useful facts only.'
        }
      ],
    );

    onLog('Nimbus merging final answer…');
    final finalAns = await agentChat(
      agentId: 'nimbus',
      messages: [
        {
          'role': 'user',
          'content':
              'Goal:\n$ctx\n\nPlan:\n$plan\n\nCoder notes:\n$code\n\nResearch:\n$research\n\nWrite the final useful answer for the user. Plain text only.'
        }
      ],
    );
    onLog('Done');
    return cleanOutput(finalAns);
  }

  static Future<String?> _agentOpenRouter(
    String agentId,
    List<Map<String, String>> messages,
  ) async {
    final key = Env.openRouterKey.trim();
    if (key.isEmpty) return null;
    final a = Agents.byId(agentId);
    final system =
        '$_baseSystem\n\nYou are ${a.name} (${a.role}) of JagX Bot.\n${a.systemHint}';
    return _openRouter(
      key: key,
      system: system,
      messages: messages,
      preferModel: a.openRouterModel,
    );
  }

  /// Start a fresh V2 thread when the user taps New chat.
  static Future<void> resetCurrentConversation() async {
    final userId = Auth.user?.id;
    if (userId == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('jx_v2_conversation_$userId');
  }

  static Future<String?> _jagxChat({
    required List<Map<String, String>> messages,
    required String modelId,
  }) async {
    final lastUser = messages.reversed.firstWhere(
      (m) => m['role'] == 'user',
      orElse: () => <String, String>{},
    );
    final text = (lastUser['content'] ?? '').toString().trim();
    if (text.isEmpty) return null;

    final history = <Map<String, String>>[];
    for (final m in messages) {
      final role = m['role'];
      final content = m['content'] ?? '';
      if (role == 'user' || role == 'assistant') {
        history.add({'role': role!, 'content': content});
      }
    }
    // The current prompt is sent in the message field separately.
    if (history.isNotEmpty && history.last['role'] == 'user') {
      history.removeLast();
    }

    // Signed-in users use the authenticated V2 endpoint. V2 verifies the
    // Supabase access token server-side and owns private conversations/memory.
    // Signed-out sessions retain access to the rate-limited public endpoint.
    final accessToken = Auth.session?.accessToken;
    final signedIn = accessToken != null && accessToken.isNotEmpty;
    final prefs = await SharedPreferences.getInstance();
    final userId = Auth.user?.id;
    final conversationKey = signedIn && userId != null
        ? 'jx_v2_conversation_$userId'
        : null;
    final conversationId = conversationKey == null
        ? null
        : prefs.getString(conversationKey);

    final headers = <String, dynamic>{
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream',
      if (signedIn) 'Authorization': 'Bearer $accessToken',
    };
    final endpoint = signedIn ? '/api/chat' : '/api/public-chat';

    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final res = await _dio.post(
          '$_base$endpoint',
          options: Options(
            headers: headers,
            responseType: ResponseType.plain,
            validateStatus: (s) => s != null && s < 500,
          ),
          data: {
            'message': text,
            if (history.isNotEmpty) 'history': history,
            if (signedIn && conversationId != null)
              'conversation_id': conversationId,
            'mode': modelId == 'forge' ? 'council' : 'loop',
          },
        );

        final raw = res.data?.toString() ?? '';
        if (res.statusCode != 200) {
          var detail = 'The AI service rejected the request.';
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map) {
              detail = (decoded['detail'] ?? decoded['message'] ?? detail).toString();
            }
          } catch (_) {
            if (raw.trim().isNotEmpty) {
              final value = raw.trim();
              detail = value.substring(0, value.length > 300 ? 300 : value.length);
            }
          }
          if (res.statusCode == 401 && signedIn) {
            if (conversationKey != null) await prefs.remove(conversationKey);
            return 'Your JagX session could not be verified by JagX AI V2. Sign out and sign in again. Details: $detail';
          }
          return 'JagX AI request failed (HTTP ${res.statusCode}): $detail';
        }

        final answer = StringBuffer();
        String? streamError;
        for (final line in raw.split(RegExp(r'\r?\n'))) {
          if (!line.startsWith('data:')) continue;
          final eventText = line.substring(5).trim();
          if (eventText.isEmpty || eventText == '[DONE]') continue;
          try {
            final event = jsonDecode(eventText);
            if (event is! Map) continue;
            final kind = (event['type'] ?? event['event'] ?? '').toString();
            if (kind == 'conversation' && signedIn && conversationKey != null) {
              final newId = event['conversation_id']?.toString();
              if (newId != null && newId.isNotEmpty) {
                await prefs.setString(conversationKey, newId);
              }
            } else if (kind == 'token') {
              answer.write(event['text'] ?? event['token'] ?? '');
            } else if (kind == 'answer') {
              final finalText =
                  (event['text'] ?? event['response'] ?? '').toString();
              if (finalText.trim().isNotEmpty) {
                answer
                  ..clear()
                  ..write(finalText);
              }
            } else if (kind == 'error') {
              streamError = (event['message'] ?? event['detail'] ??
                      'The AI provider could not complete the request.')
                  .toString();
            }
          } catch (_) {
            // Ignore malformed keep-alive or non-JSON SSE lines.
          }
        }

        if (answer.toString().trim().isNotEmpty) {
          return answer.toString().trim();
        }
        if (streamError != null) {
          return 'JagX AI could not respond: $streamError';
        }
        return 'JagX AI returned an empty response. Please try again.';
      } on DioException catch (error) {
        if (attempt < 2) {
          await Future.delayed(Duration(seconds: 2 + attempt * 2));
          continue;
        }
        return 'JagX AI connection failed: ${error.type.name}. Check your internet connection and try again.';
      } catch (error) {
        return 'JagX AI could not read the server response: ${error.runtimeType}.';
      }
    }
    return 'JagX AI could not connect after three attempts. Please try again.';
  }

  static Future<String?> _openRouter({
    required String key,
    required String system,
    required List<Map<String, String>> messages,
    String? preferModel,
  }) async {
    final models = <String>[
      if (preferModel != null && preferModel.isNotEmpty) preferModel,
      ..._orModels,
    ];
    for (final model in models) {
      try {
        final res = await _dio.post(
          'https://openrouter.ai/api/v1/chat/completions',
          options: Options(
            headers: {
              'Authorization': 'Bearer $key',
              'HTTP-Referer': 'https://jagxai.name.ng',
              'X-Title': 'JagX AI',
              'Content-Type': 'application/json',
            },
            validateStatus: (s) => s != null && s < 500,
          ),
          data: {
            'model': model,
            'messages': [
              {'role': 'system', 'content': system},
              ...messages,
            ],
            'temperature': 0.35,
            'max_tokens': 2048,
          },
        );
        if (res.statusCode == 200) {
          final choices = res.data['choices'];
          if (choices is List && choices.isNotEmpty) {
            final content = choices[0]['message']?['content']?.toString();
            if (content != null && content.trim().isNotEmpty) {
              return content.trim();
            }
          }
        }
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  static String _localFallback(List<Map<String, String>> messages) {
    final last = messages.reversed
        .firstWhere((m) => m['role'] == 'user', orElse: () => {'content': ''});
    final t = (last['content'] ?? '').toLowerCase().trim();
    if (t.isEmpty) return 'Say something and I will answer.';
    if (RegExp(r'^(hi|hello|hey|yo|sup)\b').hasMatch(t)) {
      return 'Hi. I am JagX AI, built by JagX and JRILICENSE. How can I help?';
    }
    return 'The model is waking up. Try again in a moment.';
  }

  static Future<String?> imagine(String prompt) async {
    final encoded = Uri.encodeComponent(prompt);
    return 'https://image.pollinations.ai/prompt/$encoded?width=1024&height=1024&nologo=true';
  }
}
