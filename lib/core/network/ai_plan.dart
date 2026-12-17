import 'dart:convert';

import 'package:http/http.dart' as http;

/// Session only. Never include the API key in device exports or BLE logs.
class AiConnection {
  const AiConnection(this.endpoint, this.model, this.key);
  final Uri endpoint;
  final String model;
  final String key;
  static AiConnection? current;

  /// Resolve locally. Never probe guessed hosts with the user's key.
  static Uri? resolveEndpoint(String input) {
    final raw = input
        .trim()
        .replaceAll(r'\:', ':')
        .replaceAll(r'\.', '.')
        .replaceAll(r'\/', '/');
    if (raw.isEmpty || RegExp(r'[\s\\?#]').hasMatch(raw)) return null;
    final value = raw.startsWith('//')
        ? 'https:$raw'
        : raw.contains('://')
        ? raw
        : 'https://$raw';
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.host.contains('%') ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535))) {
      return null;
    }
    var path = uri.path
        .replaceAll(RegExp('/+'), '/')
        .replaceFirst(RegExp(r'/+$'), '');
    if (path.endsWith('/chat/completions')) return uri.replace(path: path);
    if (path.endsWith('/chat')) return uri.replace(path: '$path/completions');
    path = path.replaceFirst(RegExp(r'/(models|responses|completions)$'), '');
    if (uri.host == 'openrouter.ai' &&
        (path.isEmpty || path == '/v1' || path == '/api')) {
      path = '/api/v1';
    } else if (uri.host == 'generativelanguage.googleapis.com' &&
        (path.isEmpty || path == '/v1beta')) {
      path = '/v1beta/openai';
    } else if (uri.host == 'api.groq.com' &&
        (path.isEmpty || path == '/v1' || path == '/openai')) {
      path = '/openai/v1';
    } else if (path.isEmpty || path.endsWith('/api')) {
      path += '/v1';
    }
    return uri.replace(path: '$path/chat/completions');
  }

  Uri get chatEndpoint =>
      resolveEndpoint(endpoint.toString()) ?? (throw const FormatException());
}

typedef AiStep = ({int button, int seconds});

Stream<AiStep> generatePlan(
  http.Client client,
  AiConnection api,
  Set<int> allowed,
  int limit,
  String prompt,
) async* {
  if (api.endpoint.scheme != 'https' ||
      api.endpoint.host.isEmpty ||
      api.endpoint.userInfo.isNotEmpty ||
      allowed.isEmpty ||
      limit < 1 ||
      limit > 300) {
    throw const FormatException();
  }
  final request = http.Request('POST', api.chatEndpoint)
    ..followRedirects = false
    ..headers.addAll({
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream',
      if (api.key.isNotEmpty) 'Authorization': 'Bearer ${api.key}',
    })
    ..bodyBytes = utf8.encode(
      jsonEncode({
        'model': api.model,
        'stream': true,
        'messages': [
          {
            'role': 'system',
            'content':
                'Create a timed sequence for a programmable controller. Output ONLY newline separated JSON objects, no markdown. Each line must contain exactly two integers: {"button":N,"seconds":S}. Allowed buttons: ${allowed.join(",")}. Smaller speed numbers are gentler. Numbers 4+ may be distinct programs. Each step lasts 1 to 10 seconds. Total at most $limit seconds. End when done.',
          },
          {
            'role': 'user',
            'content': prompt.isEmpty ? 'Create a varied sequence.' : prompt,
          },
        ],
      }),
    );
  final response = await client
      .send(request)
      .timeout(const Duration(seconds: 60));
  if (response.statusCode != 200) {
    throw http.ClientException('HTTP ${response.statusCode}');
  }
  var total = 0;
  var bytes = 0;
  var pending = '';
  final lines = response.stream
      .timeout(const Duration(seconds: 60))
      .map((data) {
        bytes += data.length;
        if (bytes > 262144) throw const FormatException();
        return data;
      })
      .transform(utf8.decoder)
      .transform(const LineSplitter());
  await for (final line in lines) {
    if (!line.startsWith('data:')) continue;
    final payload = line.substring(5).trim();
    final done = payload == '[DONE]';
    if (done) {
      pending += '\n';
    } else {
      final choices = jsonDecode(payload)['choices'] as List;
      if (choices.isEmpty) continue;
      final content = choices.first['delta']['content'];
      if (content == null) continue;
      pending += content as String;
    }
    while (pending.contains('\n')) {
      final split = pending.indexOf('\n');
      final row = pending.substring(0, split).trim();
      pending = pending.substring(split + 1);
      if (row.isEmpty ||
          row == '```' ||
          row == '```json' ||
          row == '```jsonl') {
        continue;
      }
      final obj = jsonDecode(row);
      if (obj is! Map || obj.length != 2) throw const FormatException();
      final button = obj['button'], seconds = obj['seconds'];
      if (button is! int ||
          !allowed.contains(button) ||
          seconds is! int ||
          seconds < 1 ||
          seconds > 10 ||
          total + seconds > limit) {
        throw const FormatException();
      }
      total += seconds;
      yield (button: button, seconds: seconds);
      if (total == limit) return;
    }
    if (done && total > 0) return;
  }
  throw const FormatException();
}
