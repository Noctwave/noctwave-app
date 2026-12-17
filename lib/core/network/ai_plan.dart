import 'dart:convert';

import 'package:http/http.dart' as http;

/// Session only. Never include the API key in device exports or BLE logs.
class AiConnection {
  const AiConnection(this.endpoint, this.model, this.key);
  final Uri endpoint;
  final String model;
  final String key;
  static AiConnection? current;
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
  final request = http.Request('POST', api.endpoint)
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
      .timeout(const Duration(seconds: 20));
  if (response.statusCode != 200) {
    throw http.ClientException('HTTP ${response.statusCode}');
  }
  var total = 0;
  var bytes = 0;
  var pending = '';
  final lines = response.stream
      .timeout(const Duration(seconds: 20))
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
      if (row.isEmpty) continue;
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
