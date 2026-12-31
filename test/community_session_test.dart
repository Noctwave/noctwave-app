import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noctwave_app/core/models/device_profile.dart';
import 'package:noctwave_app/core/network/community_api.dart';
import 'package:noctwave_app/core/network/community_session.dart';
import 'package:noctwave_app/core/network/zlmicro_api.dart';
import 'package:noctwave_app/core/storage/local_store.dart';
import 'package:noctwave_app/features/community.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'community_api_test.dart' show card;

class _Feed extends CommunityApi {
  _Feed() : super('unused');
  @override
  Future<({List<CommunityPost> posts, int invalid})> saved() async =>
      (posts: <CommunityPost>[], invalid: 0);
  @override
  Future<List<CommunityPost>> feed([CommunityPost? before]) async => [
    CommunityPost.parse(card),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final code = 'a' * 43, token = 'b' * 43;
  const author = '00000000-0000-4000-8000-000000000003';
  final sessionData = {'nick': 'Moon7', 'author': author, 'token': token};
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('Telegram callback bound to this login, nickname chosen explicitly and restored offline', () async {
    late String challenge;
    var calls = 0;
    final session = CommunitySession(
      browser: (url) async {
        final uri = Uri.parse(url);
        expect(uri.queryParameters.keys, ['challenge']);
        challenge = uri.queryParameters['challenge']!;
        return 'com.noctwave.login://callback?state=$challenge&code=$code';
      },
      clientFactory: () => MockClient((request) async {
        final body = jsonDecode(request.body);
        expect(request.followRedirects, isFalse);
        expect(request.url.query, isEmpty);
        if (request.url.path.endsWith('/logout')) {
          expect(request.headers['x-community-session'], token);
          return http.Response('{"ok":true}', 200);
        }
        expect(request.headers.containsKey('x-community-session'), isFalse);
        expect(body['code'], code);
        expect(
          sha256.convert(utf8.encode(body['verifier'])).toString(),
          challenge,
        );
        calls++;
        if (calls == 1) {
          expect(body.containsKey('nick'), isFalse);
          return http.Response('{"signup":true}', 200);
        }
        if (calls == 2) return http.Response('{"error":"taken"}', 200);
        expect(body['nick'], 'Moon7');
        return http.Response(jsonEncode(sessionData), 200);
      }),
    );
    await session.login((error) async => error == null ? 'Taken' : 'Moon7');
    expect(session.nick, 'Moon7');
    final restored = CommunitySession();
    await restored.restore();
    expect(restored.author, author);
    await session.signOut();
    final signedOut = CommunitySession();
    await signedOut.restore();
    expect(signedOut.nick, isNull);
  });
  test(
    'Untrusted or duplicate callback parameters do not reach the server',
    () async {
      for (final path in [
        'https://callback',
        'com.noctwave.login://other',
        'com.noctwave.login://callback',
      ]) {
        final s = CommunitySession(
          browser: (url) async => '$path?state=bad&code=$code&code=$code',
          clientFactory: () => throw StateError('unexpected network'),
        );
        await expectLater(
          s.login((_) async => null),
          throwsA(isA<CommunityError>()),
        );
      }
    },
  );
  testWidgets(
    'Signed-in user switches reactions and submits only the portable copy of a 4923 recording',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.open();
      final device = ZlmicroApi.parseProductResponse('4923', {
        'BroadcastPrefix': '77 62 4d 53 45',
        'ClassicId': [
          {'Id': 3},
        ],
      });
      final channel = device.channels.first;
      await store.saveDevices([device]);
      await store.savePatterns([
        RecordedPattern(
          id: 'local-id',
          name: 'Private recording',
          deviceId: device.id,
          durationMs: 1000,
          events: [
            PatternEvent(
              atMs: 0,
              channelId: channel.id,
              cmdHex: channel.presets.first.cmdHex,
            ),
            PatternEvent(
              atMs: 1000,
              channelId: channel.id,
              cmdHex: channel.stopCmdHex,
            ),
          ],
        ),
      ]);
      final changes = <int>[];
      Map? publication;
      final s = CommunitySession(
        browser: (url) async =>
            'com.noctwave.login://callback?state=${Uri.parse(url).queryParameters['challenge']}&code=$code',
        clientFactory: () => MockClient((r) async {
          final op = r.url.pathSegments.last;
          if (op == 'finish') {
            return http.Response(jsonEncode(sessionData), 200);
          }
          expect(r.headers['x-community-session'], token);
          final data = jsonDecode(utf8.decode(r.bodyBytes));
          if (op == 'votes') return http.Response('{"votes":{}}', 200);
          if (op == 'vote') {
            changes.add(data['value']);
            return http.Response(
              jsonEncode({'vote': changes.last, 'likes': 3, 'dislikes': 0}),
              200,
            );
          }
          if (op == 'publish') {
            publication = data;
            return http.Response(jsonEncode({'id': card['id']}), 200);
          }
          fail(op);
        }),
      );
      await s.login((_) async => null);
      t.view.physicalSize = const Size(375, 812);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(
        MaterialApp(
          home: CommunityPage(
            nick: s.nick,
            account: () {},
            session: s,
            store: store,
            guest: _Feed(),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('Мне есть 18 · Открыть ленту'));
      await t.pumpAndSettle();
      for (final icon in [
        Icons.favorite_border_rounded,
        Icons.thumb_down_outlined,
        Icons.thumb_down_rounded,
      ]) {
        await t.tap(find.byIcon(icon));
        await t.pumpAndSettle();
      }
      expect(changes, [1, -1, 0]);
      await t.tap(find.byTooltip('Опубликовать'));
      await t.pumpAndSettle();
      await t.tap(find.text('Private recording'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Волна');
      await t.pumpAndSettle();
      await t.tap(find.text('Отправить на проверку'));
      await t.pumpAndSettle();
      expect(
        publication!.keys,
        unorderedEquals([
          'title',
          'request_id',
          'body',
          'tracks',
          'version',
          'duration_ms',
        ]),
      );
      expect(publication!['title'], 'Волна');
      expect(base64Decode(publication!['body']), [0, 0, 0, 34, 232, 3, 0, 0]);
      expect(store.loadPatterns().single.name, 'Private recording');
    },
  );
}
