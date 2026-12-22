import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class StreamEvent {
  final String type;
  final String? content;
  final String? modelId;
  final int? promptTokens;
  final int? completionTokens;
  final int? totalTokens;

  StreamEvent({
    required this.type,
    this.content,
    this.modelId,
    this.promptTokens,
    this.completionTokens,
    this.totalTokens,
  });

  factory StreamEvent.fromJson(Map<String, dynamic> json) {
    final type = json['type'] as String? ?? 'unknown';
    return StreamEvent(
      type: type,
      content: switch (type) {
        'phase' => json['phase'] as String?,
        'error' => json['message'] as String?,
        _ => json['content'] as String?,
      },
      modelId: json['model_id'] as String?,
      promptTokens:
          (json['usage'] as Map<String, dynamic>?)?['prompt_tokens'] as int?,
      completionTokens:
          (json['usage'] as Map<String, dynamic>?)?['completion_tokens']
              as int?,
      totalTokens:
          (json['usage'] as Map<String, dynamic>?)?['total_tokens'] as int?,
    );
  }
}

/// Persists JWT auth session and server URL in SharedPreferences.

/// Persists JWT auth session and server URL in SharedPreferences.
class AuthStore {
  static const _keyToken = 'milos.auth.token';
  static const _keyEmail = 'milos.auth.email';
  static const _keyServerUrl = 'milos.server.url';
  static const _keyModelsCache = 'milos.ai.models.v1';

  static const defaultServerUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://milos-mustapha-laadnanis-projects.vercel.app',
  );

  static final _stalePreviewRe = RegExp(
    r'^https://milos-[a-z0-9]+-mustapha-laadnanis-projects\.vercel\.app$',
    caseSensitive: false,
  );

  static Future<({String? token, String? email})> loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_keyToken);
    final email = prefs.getString(_keyEmail);
    if (token == null || token.isEmpty) return (token: null, email: null);
    return (token: token, email: email);
  }

  static Future<void> saveSession(String token, String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyToken, token);
    await prefs.setString(_keyEmail, email);
  }

  static Future<void> clearSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyToken);
    await prefs.remove(_keyEmail);
  }

  static Future<String> loadServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_keyServerUrl)?.trim();
    if (saved != null && saved.isNotEmpty) {
      final clean = _stripTrailingSlash(saved);
      if (_stalePreviewRe.hasMatch(clean)) {
        final prod = _stripTrailingSlash(defaultServerUrl);
        await prefs.setString(_keyServerUrl, prod);
        await prefs.remove(_keyModelsCache);
        return prod;
      }
      return clean;
    }
    return _stripTrailingSlash(defaultServerUrl);
  }

  static Future<void> saveServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final prev = prefs.getString(_keyServerUrl);
    final clean = _stripTrailingSlash(url.trim());
    if (clean.isEmpty) {
      await prefs.remove(_keyServerUrl);
    } else {
      await prefs.setString(_keyServerUrl, clean);
    }
    if (prev != clean) {
      await prefs.remove(_keyModelsCache);
    }
  }

  static String _stripTrailingSlash(String s) =>
      s.endsWith('/') ? s.substring(0, s.length - 1) : s;
}

class ApiException implements Exception {
  const ApiException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;
  @override
  String toString() => message;
}

/// Minimal Dart-only HTTP client for the MILOS Rust backend.
class ApiClient {
  static Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    final res = await _request(
      'POST',
      '/api/auth/login',
      body: {'email': email.trim(), 'password': password},
      requireAuth: false,
    );
    final token = res['token'] as String? ?? '';
    final userEmail = res['email'] as String? ?? email.trim();
    if (token.isEmpty) throw const ApiException('Server returned empty token.');
    await AuthStore.saveSession(token, userEmail);
    return res;
  }

  static Future<Map<String, dynamic>> syncBackup(
    Map<String, dynamic> payload,
  ) => _request('POST', '/api/backup/sync', body: payload);

  static Future<Map<String, dynamic>> restoreBackup() =>
      _request('GET', '/api/backup/restore');

  static Future<Map<String, dynamic>> fetchDailyReports() =>
      _request('GET', '/api/reports/daily');

  static Future<void> clearBackup() async {
    await _request('DELETE', '/api/backup/clear');
  }

  static Future<List<Map<String, dynamic>>> listApiKeys() async {
    final res = await _request('GET', '/api/auth/pats');
    final keys = res['keys'];
    if (keys is! List) return const [];
    return keys.whereType<Map<String, dynamic>>().toList();
  }

  static Future<String> createApiKey(String name) async {
    final res = await _request('POST', '/api/auth/pats', body: {'name': name});
    final key = res['key'];
    if (key is! String || key.isEmpty) {
      throw const ApiException('Server did not return a key.');
    }
    return key;
  }

  static Future<void> deleteApiKey(String id) async {
    await _request('DELETE', '/api/auth/pats/$id');
  }

  static Future<Map<String, dynamic>> fetchAiModels({String? currentVersion}) {
    final query = (currentVersion != null && currentVersion.isNotEmpty)
        ? '?version=${Uri.encodeQueryComponent(currentVersion)}'
        : '';
    return _request('GET', '/api/ai/models$query');
  }

  static Future<String> aiChat({
    required String model,
    required List<Map<String, String>> messages,
    String? currentDatetime,
    List<String> memories = const [],
    List<Map<String, dynamic>>? existingTasks,
  }) async {
    final res = await _request(
      'POST',
      '/api/ai/chat',
      body: {
        'model': model,
        'messages': messages,
        'current_datetime': ?currentDatetime,
        if (memories.isNotEmpty) 'memories': memories,
        'existing_tasks': ?existingTasks,
      },
      timeoutSeconds: 65,
    );
    return (res['content'] as String? ?? '').trim();
  }

  /// Streams chat responses from the new /api/ai/chat/stream endpoint.
  /// Emits events for phase changes (thinking/answer), text deltas, and completion.
  static Stream<StreamEvent> aiChatStream({
    required String model,
    required List<Map<String, String>> messages,
    String? currentDatetime,
    List<String> memories = const [],
    List<Map<String, dynamic>>? existingTasks,
  }) async* {
    if (kIsWeb) {
      yield StreamEvent(
        type: 'error',
        content: 'Backend sync requires mobile or desktop.',
      );
      return;
    }

    final token = (await AuthStore.loadSession()).token;
    if (token == null || token.isEmpty) {
      yield StreamEvent(type: 'error', content: 'Not signed in.');
      return;
    }

    final baseUrl = await AuthStore.loadServerUrl();
    final uri = Uri.parse('$baseUrl/api/ai/chat/stream');

    final request = http.Request('POST', uri);
    request.headers['Authorization'] = 'Bearer $token';
    request.headers['Content-Type'] = 'application/json';
    request.headers['Accept'] = 'text/event-stream';
    request.body = jsonEncode({
      'model': model,
      'messages': messages,
      'current_datetime': ?currentDatetime,
      if (memories.isNotEmpty) 'memories': memories,
      'existing_tasks': ?existingTasks,
    });

    final client = http.Client();
    try {
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 120));

      if (response.statusCode != 200) {
        final body = await response.stream.transform(utf8.decoder).join();
        yield StreamEvent(type: 'error', content: body);
        return;
      }

      final sseStream = response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter());

      await for (final line in sseStream) {
        if (line.startsWith('data:')) {
          final data = line.substring(5).trim();
          if (data.isEmpty || data == '[DONE]') continue;

          try {
            final json = jsonDecode(data) as Map<String, dynamic>;
            yield StreamEvent.fromJson(json);
          } catch (e) {
            yield StreamEvent(
              type: 'error',
              content: 'Failed to parse SSE event: $e',
            );
          }
        }
      }
    } on SocketException catch (e) {
      yield StreamEvent(
        type: 'error',
        content: 'Connection error: ${e.message}',
      );
    } on TimeoutException {
      yield StreamEvent(type: 'error', content: 'Stream timed out.');
    } catch (e) {
      yield StreamEvent(type: 'error', content: 'Stream error: $e');
    } finally {
      client.close();
    }
  }

  static Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool requireAuth = true,
    int timeoutSeconds = 15,
  }) async {
    if (kIsWeb) {
      throw const ApiException('Backend sync requires mobile or desktop.');
    }

    String? token;
    if (requireAuth) {
      token = (await AuthStore.loadSession()).token;
      if (token == null || token.isEmpty) {
        throw const ApiException('Not signed in.', statusCode: 401);
      }
    }

    final baseUrl = await AuthStore.loadServerUrl();
    final uri = Uri.parse('$baseUrl$path');
    final client = HttpClient()
      ..connectionTimeout = Duration(seconds: timeoutSeconds);

    try {
      final req = await client.openUrl(method, uri);
      req.headers.contentType = ContentType.json;
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (token != null) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        req.contentLength = bytes.length;
        req.add(bytes);
      }

      final res = await req.close().timeout(Duration(seconds: timeoutSeconds));
      final raw = await res.transform(utf8.decoder).join();

      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw ApiException(
          _extractError(raw, res.statusCode),
          statusCode: res.statusCode,
        );
      }
      if (raw.trim().isEmpty) return {};
      final decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : {'data': decoded};
    } on SocketException catch (e) {
      throw ApiException('Connection error: ${e.message}');
    } on TimeoutException {
      throw const ApiException('Server request timed out.');
    } finally {
      client.close();
    }
  }

  static String _extractError(String body, int status) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is String) {
        return decoded['error'] as String;
      }
    } catch (_) {}
    return body.isNotEmpty ? body : 'Server error ($status)';
  }
}
