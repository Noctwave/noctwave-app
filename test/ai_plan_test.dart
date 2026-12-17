import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noctwave_app/core/network/ai_plan.dart';
import 'package:noctwave_app/core/network/zlmicro_api.dart';

void main() {
  test('Base URL and full URL both target chat completions', () {
    for (final path in ['/v1', '/v1/', '/v1/chat/completions', '']) {
      expect(
        AiConnection(
          Uri.https('example.org', path),
          'demo',
          '',
        ).chatEndpoint.path,
        '/v1/chat/completions',
      );
    }
  });
  test('Адрес API дополняется один раз с сохранением хоста и пути', () {
    for (final item in {
      ' ai.xdnew.space ': 'ai.xdnew.space/v1/chat/completions',
      r'https\://ai.xdnew\.space/v1': 'ai.xdnew.space/v1/chat/completions',
      'example.org:8443/proxy/v2/chat/':
          'example.org:8443/proxy/v2/chat/completions',
      'example.org/api/v1/models': 'example.org/api/v1/chat/completions',
      'example.org/api/': 'example.org/api/v1/chat/completions',
      'example.org/v1/responses': 'example.org/v1/chat/completions',
      'openrouter.ai': 'openrouter.ai/api/v1/chat/completions',
      'api.groq.com': 'api.groq.com/openai/v1/chat/completions',
      'generativelanguage.googleapis.com':
          'generativelanguage.googleapis.com/v1beta/openai/chat/completions',
    }.entries) {
      final uri = AiConnection.resolveEndpoint(item.key)!;
      expect(uri.toString(), 'https://${item.value}');
      expect(AiConnection.resolveEndpoint(uri.toString()), uri);
    }
    for (final invalid in [
      '',
      'http://example.org',
      'https://a@b.org',
      'a.org?key=x',
      'a.org#x',
      'a b.org',
    ]) {
      expect(AiConnection.resolveEndpoint(invalid), isNull);
    }
  });
  final api = AiConnection(
    Uri.https('example.org', '/v1/chat/completions'),
    'demo',
    'test',
  );
  Stream<AiStep> run(List<String> fragments) {
    final client = MockClient((request) async {
      expect(request.followRedirects, isFalse);
      expect(jsonDecode(request.body)['stream'], true);
      final data = fragments
          .map(
            (text) =>
                'data: ${jsonEncode({
                  'choices': [
                    {
                      'delta': {'content': text},
                    },
                  ],
                })}\n\n',
          )
          .join();
      return http.Response('${data}data: [DONE]\n\n', 200);
    });
    return generatePlan(client, api, {1, 3}, 10, 'test');
  }

  test('SSE handles split steps and final line', () async {
    expect(
      await run(['{"but', 'ton":1,"seconds":3}\n{"button":3,"seconds":2}'])
          .toList(),
      [(button: 1, seconds: 3), (button: 3, seconds: 2)],
    );
  });
  for (final row in [
    '{"button":2,"seconds":2}',
    '{"button":1,"seconds":0}',
    '{"button":1,"seconds":3,"hex":"AA"}',
    '{"button":1,"seconds":8}\n{"button":3,"seconds":4}',
  ]) {
    test('Invalid plan $row', () async {
      await expectLater(run([row]).toList(), throwsFormatException);
    });
  }
  test('AAGS079 keeps both banks for ClassicId 3', () {
    final ch = ZlmicroApi.parseProductResponse('4923', {
      'BroadcastPrefix': '77 62 4d 53 45',
      'ClassicId': [
        {'Id': 3},
      ],
    }).channels;
    expect(ch.map((c) => c.id), ['ch_stroke', 'ch_vibe']);
    expect(ch.first.presets.length, 9);
    expect(ch.last.presets.length, 9);
  });
}
