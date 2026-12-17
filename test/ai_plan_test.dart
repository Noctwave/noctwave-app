import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noctwave_app/core/network/ai_plan.dart';
import 'package:noctwave_app/core/network/zlmicro_api.dart';

void main() {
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
