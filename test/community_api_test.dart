import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noctwave_app/core/network/community_api.dart';
import 'package:noctwave_app/features/community.dart';

const card = {
  'id': '00000000-0000-4000-8000-000000000001',
  'author': '00000000-0000-4000-8000-000000000002',
  'nick': 'moon',
  'title': 'Лунный свет',
  'duration_ms': 1000,
  'tracks': 1,
  'published_at': '2026-12-31T12:00:00+00:00',
  'likes': 2,
  'preview': [20, 40, 0],
};
Map<String, Object> payload(List<int> bytes) => {
  'id': card['id']!,
  'duration_ms': 1000,
  'version': 1,
  'tracks': 1,
  'body_base64': base64Encode(bytes),
  'sha256_hex': sha256.convert(bytes).toString(),
};

class _EmptyLibrary extends CommunityApi {
  _EmptyLibrary(super.key, {required super.clientFactory});
  @override
  Future<({List<CommunityPost> posts, int invalid})> saved() async =>
      (posts: <CommunityPost>[], invalid: 0);
}

void main() {
  const key = 'sb_publishable_test';
  final body = payload([0, 0, 0, 20, 144, 1, 0, 40, 88, 2, 0, 0]);
  final post = CommunityPost.parse(card);
  test('Guest API uses only the public key and cursor, saves a checked offline copy', () async {
    final root = await Directory.systemTemp.createTemp('noctwave-test-');
    addTearDown(() => root.delete(recursive: true));
    var calls = 0;
    final api = CommunityApi(
      key,
      directory: () async => root,
      clientFactory: () => MockClient((r) async {
        expect(r.headers['apikey'], key);
        expect(r.headers.containsKey('authorization'), isFalse);
        expect(r.url.host, 'zougqlzckkwbkkzzsukt.supabase.co');
        expect(r.followRedirects, isFalse);
        if (calls++ == 0) {
          expect(r.url.path, '/rest/v1/rpc/community_feed');
          expect(jsonDecode(r.body), {
            'before_id': post.id,
            'before_time': post.published,
          });
          return http.Response.bytes(utf8.encode(jsonEncode([card])), 200);
        }
        expect(r.url.path, '/rest/v1/rpc/community_rhythm');
        expect(jsonDecode(r.body), {'requested': post.id});
        return http.Response(
          jsonEncode([
            {...body, 'ignored': 'private'},
          ]),
          200,
        );
      }),
    );
    final item = (await api.feed(post)).single;
    expect(item.title, post.title);
    await api.save(item);
    final offline = CommunityApi(
      key,
      directory: () async => root,
      clientFactory: () => throw StateError('offline'),
    );
    expect((await offline.saved()).posts.single.id, post.id);
    final file = File('${root.path}/community-v1/${post.id}.json');
    expect(await file.readAsString(), isNot(contains('private')));
    final withdrawn = CommunityApi(
      key,
      directory: () async => root,
      clientFactory: () => MockClient((_) async => http.Response('[]', 200)),
    );
    await expectLater(withdrawn.save(item), throwsFormatException);
    expect((await offline.saved()).posts.single.id, post.id);
    await file.writeAsString('{');
    expect((await offline.saved()).invalid, 1);
    await offline.remove(post);
    expect(await file.exists(), isFalse);
    expect(calls, 2);
  });
  test('Reject an untrusted ID, preview and mismatched or unsafe body', () {
    for (final row in [
      {...card, 'id': '../name'},
      {
        ...card,
        'preview': [101],
      },
      {...card, 'tracks': 3},
    ]) {
      expect(() => CommunityPost.parse(row), throwsFormatException);
    }
    for (final row in [
      {...body, 'id': post.author},
      {...body, 'version': 2},
      {...body, 'sha256_hex': 'invalid'},
      {...body, 'duration_ms': 2000},
      payload([0, 0, 0, 20, 232, 3, 0, 40]),
    ]) {
      expect(() => post.checkedCopy(row), throwsFormatException);
    }
  });
  test('Reject redirects, oversized replies and non-public keys', () async {
    for (final res in [
      http.Response('', 302),
      http.Response(' ' * 72001 + '[]', 200),
    ]) {
      final api = CommunityApi(
        key,
        clientFactory: () => MockClient((_) async => res),
      );
      await expectLater(
        api.feed(),
        throwsA(anyOf(isA<HttpException>(), isA<FormatException>())),
      );
    }
    await expectLater(
      CommunityApi(
        'private',
        clientFactory: () => throw StateError('unexpected network'),
      ).feed(),
      throwsFormatException,
    );
  });
  testWidgets('No connection before opt-in. Guest UI shows only server data', (
    t,
  ) async {
    var calls = 0;
    final api = _EmptyLibrary(
      key,
      clientFactory: () => MockClient((r) async {
        calls++;
        return http.Response.bytes(utf8.encode(jsonEncode([card])), 200);
      }),
    );
    await t.pumpWidget(
      MaterialApp(
        home: CommunityPage(
          nick: null,
          account: () => fail('login'),
          guest: api,
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Сохранённое'));
    await t.pumpAndSettle();
    expect(calls, 0);
    await t.tap(find.text('Новое'));
    await t.pumpAndSettle();
    await t.tap(find.text('Мне есть 18 · Открыть ленту'));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.text(post.title), findsOneWidget);
    expect(find.text('Бархатная волна'), findsNothing);
    expect(find.byTooltip('Опубликовать'), findsNothing);
  });
}
