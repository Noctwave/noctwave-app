import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/community_rhythm.dart';

final _uuid = RegExp(r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$');

class CommunityPost {
  CommunityPost._(
    this.id,
    this.title,
    this.nick,
    this.author,
    this.published,
    this.duration,
    this.tracks,
    this.likes,
    this.dislikes,
    this.preview,
  );
  final String id, title, nick, author, published;
  final int duration, tracks, likes, dislikes;
  final List<int> preview;

  factory CommunityPost.parse(Object? json) {
    if (json
        case {
          'id': String id,
          'title': String title,
          'nick': String nick,
          'author': String author,
          'published_at': String published,
          'duration_ms': int ms,
          'tracks': int tracks,
          'likes': int likes,
          'preview': List bars,
        }
        when _uuid.hasMatch(id) &&
            _uuid.hasMatch(author) &&
            RegExp(r'^[A-Za-z0-9_]{3,24}$').hasMatch(nick) &&
            title.trim().isNotEmpty &&
            title.runes.length <= 60 &&
            !RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]')
                .hasMatch(title) &&
            published.length <= 40 &&
            DateTime.tryParse(published) != null &&
            ms >= 1000 &&
            ms <= 600000 &&
            (tracks == 1 || tracks == 2) &&
            likes >= 0 &&
            bars.isNotEmpty &&
            bars.length <= 48 &&
            bars.every((v) => v is int && v >= 0 && v <= 100)) {
      final dislikes = json['dislikes'] ?? 0;
      if (dislikes is! int || dislikes < 0) throw const FormatException();
      return CommunityPost._(
        id,
        title,
        nick,
        author,
        published,
        ms,
        tracks,
        likes,
        dislikes,
        List<int>.unmodifiable(bars),
      );
    }
    throw const FormatException('Некорректная карточка');
  }

  // Only persist the validated public fields and the checked portable body.
  Map<String, Object> checkedCopy(Object? data) {
    if (data
        case {
          'id': String key,
          'version': 1,
          'duration_ms': int ms,
          'tracks': int count,
          'body_base64': String encoded,
          'sha256_hex': String digest,
        }
        when key == id &&
            ms == duration &&
            count == tracks &&
            encoded.length <= CommunityRhythm.maxBytes ~/ 3 * 4) {
      final bytes = base64Decode(encoded);
      if (sha256.convert(bytes).toString() == digest) {
        CommunityRhythm.decode(
          bytes,
          version: 1,
          durationMs: ms,
          tracks: count,
        );
        return {
          'id': id,
          'version': 1,
          'duration_ms': ms,
          'tracks': count,
          'body_base64': encoded,
          'sha256_hex': digest,
          'title': title,
          'nick': nick,
          'author': author,
          'published_at': published,
          'likes': likes,
          'dislikes': dislikes,
          'preview': preview,
        };
      }
    }
    throw const FormatException('Повреждённый или несовместимый ритм');
  }
}

class CommunityApi {
  CommunityApi(
    this.key, {
    this.clientFactory = http.Client.new,
    this.directory = getApplicationSupportDirectory,
  });
  final String key;
  final http.Client Function() clientFactory;
  final Future<Directory> Function() directory;
  static const _host = 'zougqlzckkwbkkzzsukt.supabase.co';
  static const _limit = 72000;

  Future<List> _rpc(String name, Map<String, String> params) async {
    if (!key.startsWith('sb_publishable_')) {
      throw const FormatException('Нужен публичный ключ');
    }
    final request = http.Request('POST', Uri.https(_host, '/rest/v1/rpc/$name'))
      ..followRedirects = false
      ..headers.addAll({'apikey': key, 'Content-Type': 'application/json'})
      ..body = jsonEncode(params);
    final client = clientFactory();
    try {
      return await (() async {
        final response = await client.send(request);
        if (response.statusCode != 200) {
          throw HttpException('HTTP ${response.statusCode}');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (bytes.length + chunk.length > _limit) {
            throw const FormatException();
          }
          bytes.add(chunk);
        }
        final rows = jsonDecode(utf8.decode(bytes.takeBytes()));
        if (rows is! List || rows.length > 20) throw const FormatException();
        return rows;
      })().timeout(const Duration(seconds: 12));
    } finally {
      client.close();
    }
  }

  Future<List<CommunityPost>> feed([CommunityPost? before]) async {
    final rows = await _rpc('community_feed', {
      if (before != null) ...{
        'before_time': before.published,
        'before_id': before.id,
      },
    });
    return rows.map(CommunityPost.parse).toList();
  }

  Future<Directory> _folder() async =>
      Directory('${(await directory()).path}/community-v1')
          .create(recursive: true);

  Future<void> save(CommunityPost post) async {
    final rows = await _rpc('community_rhythm', {'requested': post.id});
    if (rows.length != 1) throw const FormatException('Ритм недоступен');
    final copy = post.checkedCopy(rows.single);
    final path = '${(await _folder()).path}/${post.id}.json';
    final tmp = File('$path.tmp');
    try {
      await tmp.writeAsString(jsonEncode(copy), flush: true);
      await tmp.rename(path);
    } finally {
      if (await tmp.exists()) await tmp.delete();
    }
  }

  Future<void> remove(CommunityPost post) async {
    await File('${(await _folder()).path}/${post.id}.json').delete();
  }

  Future<({List<CommunityPost> posts, int invalid})> saved() async {
    final posts = <CommunityPost>[];
    var invalid = 0;
    await for (final file in (await _folder()).list(followLinks: false)) {
      if (file is! File || !file.path.endsWith('.json')) continue;
      try {
        if (await file.length() > _limit) throw const FormatException();
        final data = jsonDecode(await file.readAsString());
        final post = CommunityPost.parse(data);
        if (!file.path.endsWith('${Platform.pathSeparator}${post.id}.json')) {
          throw const FormatException();
        }
        post.checkedCopy(data);
        posts.add(post);
      } on FormatException {
        invalid++;
      } on FileSystemException {
        invalid++;
      }
    }
    posts.sort((a, b) => b.published.compareTo(a.published));
    return (posts: posts, invalid: invalid);
  }
}
