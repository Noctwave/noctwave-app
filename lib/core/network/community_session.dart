import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:http/http.dart' as http;

class CommunityError implements Exception {
  const CommunityError(this.message, [this.code]);
  final String message;
  final String? code;
  static String describe(Object error) => error is CommunityError
      ? error.message
      : 'Не удалось связаться с сообществом. Проверь сеть и попробуй снова.';
}

class CommunitySession extends ChangeNotifier {
  CommunitySession({this.clientFactory = http.Client.new, this.browser});
  final http.Client Function() clientFactory;
  final Future<String> Function(String url)? browser;
  static const _scheme = 'com.noctwave.login';
  static const _base =
      'https://zougqlzckkwbkkzzsukt.supabase.co/functions/v1/community-auth';
  static const _key = 'noctwave.community.session.v1';
  static const _vault = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  static final _secret = RegExp(r'^[A-Za-z0-9_-]{43}$');
  String? _token, _nick, _author;
  String? get nick => _nick;
  String? get author => _author;
  bool _disposed = false;
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> restore() async {
    try {
      final raw = await _vault.read(key: _key);
      if (raw != null && !_disposed && _token == null) _accept(jsonDecode(raw));
    } catch (_) {
      // Locked or unavailable keychain must not prevent offline use.
    }
  }

  void _accept(Map<String, dynamic> data) {
    if (!_secret.hasMatch(data['token'] as String) ||
        !RegExp(r'^[A-Za-z0-9_]{3,24}$').hasMatch(data['nick'] as String) ||
        data['author'] is! String) {
      throw const FormatException();
    }
    _token = data['token'];
    _nick = data['nick'];
    _author = data['author'];
    if (!_disposed) notifyListeners();
  }

  Future<void> _persist(Map<String, dynamic> data) async {
    final copy = {
      'token': data['token'],
      'nick': data['nick'],
      'author': data['author'],
    };
    try {
      final value = jsonEncode(copy);
      await _vault.write(key: _key, value: value);
      if (await _vault.read(key: _key) != value) throw const FormatException();
    } catch (_) {
      throw const CommunityError(
        'Не удалось сохранить вход в защищённом хранилище.',
      );
    }
    _accept(copy);
  }

  Future<void> _forget() async {
    _token = null;
    _nick = null;
    _author = null;
    if (!_disposed) notifyListeners();
    await _vault.delete(key: _key);
  }

  Future<Map<String, dynamic>> action(
    String op, [
    Map<String, Object> body = const {},
  ]) async {
    final token = _token;
    if (op != 'finish' && token == null) {
      throw const CommunityError('Войди через Telegram.');
    }
    final request = http.Request('POST', Uri.parse('$_base/$op'))
      ..followRedirects = false
      ..headers.addAll({
        'Content-Type': 'application/json',
        'x-community-session': ?token,
      })
      ..body = jsonEncode(body);
    final client = clientFactory();
    try {
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 15));
      final data =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      if (data['error'] == 'expired' && token != null && token == _token) {
        await _forget();
      }
      if (response.statusCode != 200 || data.containsKey('error')) {
        throw CommunityError(switch (data['error']) {
          'expired' => 'Время входа истекло. Войди ещё раз.',
          'confirmation' => 'Подтверди удаление через тот же аккаунт Telegram.',
          'taken' => 'Ник уже занят. Выбери другой.',
          'nickname' => 'Этот ник недоступен.',
          'blocked' => 'Доступ к сообществу ограничен.',
          'missing' => 'Ритм недоступен или действие запрещено.',
          'limit' => 'Достигнут лимит. Попробуй позже.',
          'invalid' => 'Проверь данные и попробуй снова.',
          _ => 'Сообщество временно недоступно.',
        }, data['error'] as String?);
      }
      return data;
    } finally {
      client.close();
    }
  }

  Future<Map<String, String>> _proof() async {
    final rng = Random.secure();
    final verifier = base64Url
        .encode(List.generate(32, (_) => rng.nextInt(256)))
        .replaceAll('=', '');
    final challenge = sha256.convert(utf8.encode(verifier)).toString();
    final url = '$_base/start?challenge=$challenge';
    final String redirect;
    try {
      redirect =
          await (browser?.call(url) ??
                  FlutterWebAuth2.authenticate(
                    url: url,
                    callbackUrlScheme: _scheme,
                  ))
              .timeout(const Duration(minutes: 4));
    } catch (_) {
      throw const CommunityError(
        'Вход прерван. Можно повторить его из профиля.',
      );
    }
    final uri = Uri.parse(redirect);
    final code = uri.queryParameters['code'] ?? '';
    if (uri.scheme != _scheme ||
        uri.authority != 'callback' ||
        uri.path.isNotEmpty ||
        uri.hasFragment ||
        uri.queryParametersAll['state']?.length != 1 ||
        uri.queryParameters['state'] != challenge ||
        uri.queryParametersAll['code']?.length != 1 ||
        !_secret.hasMatch(code)) {
      throw const CommunityError('Не удалось проверить возврат из Telegram.');
    }
    return {'code': code, 'verifier': verifier};
  }

  Future<void> login(Future<String?> Function(String? error) chooseNick) async {
    final proof = await _proof();
    var data = await action('finish', proof);
    String? error;
    while (data['signup'] == true) {
      final name = await chooseNick(error);
      if (name == null) return;
      try {
        data = await action('finish', {...proof, 'nick': name});
      } on CommunityError catch (e) {
        if (e.code != 'nickname' && e.code != 'taken') rethrow;
        error = e.message;
      }
    }
    await _persist(data);
  }

  Future<void> rename(String nick) async {
    final data = await action('rename', {'nick': nick});
    await _persist({...data, 'author': _author, 'token': _token});
  }

  Future<void> signOut({bool delete = false}) async {
    if (delete) {
      await action('delete_account', await _proof());
      await _forget();
      return;
    }
    try {
      await action('logout');
    } catch (_) {
      throw const CommunityError(
        'На телефоне выполнен выход. Отзыв сессии на сервере не подтверждён.',
      );
    } finally {
      await _forget();
    }
  }
}
