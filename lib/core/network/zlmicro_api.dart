import 'dart:convert';

import 'package:http/http.dart' as http;

import '../ble/rf_payload_encoder.dart';
import '../data/known_devices.dart';
import '../models/device_profile.dart';

/// Одноразовый импорт профиля устройства по коду с коробки (ТЗ 6.1).
///
/// Единственный сетевой запрос приложения:
/// GET http://lovespouse.zlmicro.com/index.php?g=App&m=Diyapp&a=getproductdetail&barcode={code}&userid=-1
///
/// Реальный формат ответа (проверено живым запросом для barcode 4923):
/// { "data": { "Title", "DeviceTitle", "BarCode", "BroadcastPrefix": "77 62 4d 53 45",
///   "Pics", "Qrcode", "FuncObj": {...}, "ClassicId": [...], "IsPrecise": 1 },
///   "response": { "result": true, "errorCode": 10000 } }
///
/// Команд в этом эндпоинте нет — они подбираются из известных семейств
/// по префиксу либо через Command Hunter.
class ZlmicroApi {
  ZlmicroApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const Duration timeout = Duration(seconds: 8);
  static const _invalidProduct = ImportException(
    'Не удалось проверить модель',
    hint: 'Каталог прислал неверные данные. Повтори поиск или выбери устройство вручную.',
    retryable: true,
  );

  static Uri endpointFor(String barcode) =>
      Uri.http('lovespouse.zlmicro.com', '/index.php', <String, String>{
        'g': 'App',
        'm': 'Diyapp',
        'a': 'getproductdetail',
        'barcode': barcode,
        'userid': '-1',
      });

  /// Запрашивает модель по коду и парсит ответ в профиль.
  Future<DeviceProfile> fetchDevice(String barcode) async {
    final code = barcode.trim();
    if (!RegExp(r'^[0-9]+$').hasMatch(code)) {
      throw const ImportException(
        'Проверь код',
        hint: 'Введи только цифры с коробки устройства.',
      );
    }
    http.Response response;
    try {
      response = await _client.get(endpointFor(code)).timeout(timeout);
    } catch (_) {
      throw const ImportException(
        'Нет связи с каталогом',
        hint: 'Проверь подключение к интернету или выбери устройство вручную.',
        retryable: true,
      );
    }
    if (response.statusCode != 200) {
      throw const ImportException(
        'Каталог недоступен',
        hint: 'Повтори поиск чуть позже или выбери устройство вручную.',
        retryable: true,
      );
    }
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw _invalidProduct;
    }
    if (json is! Map<String, dynamic>) throw _invalidProduct;
    return parseProductResponse(code, json);
  }

  /// Парсит реальный JSON ответа zlmicro в DeviceProfile.
  static DeviceProfile parseProductResponse(
    String barcode,
    Map<String, dynamic> json,
  ) {
    if (json.containsKey('response')) {
      final response = json['response'];
      if (response is! Map || response['result'] is! bool) {
        throw _invalidProduct;
      }
      if (response['result'] == false) {
        throw const ImportException(
          'Устройство не найдено',
          hint: 'Сверь код с цифрами на коробке или выбери устройство вручную.',
        );
      }
    }
    final data = json.containsKey('data') ? json['data'] : json;
    if (data is! Map<String, dynamic>) throw _invalidProduct;
    if (data.containsKey('BarCode') &&
        data['BarCode'].toString().trim() != barcode) {
      throw _invalidProduct;
    }

    final title = (data['Title'] ?? '').toString().trim();
    final deviceTitle = (data['DeviceTitle'] ?? '').toString().trim();
    final name = deviceTitle.isNotEmpty
        ? deviceTitle
        : (title.isNotEmpty ? 'Модель #$title' : 'Модель #$barcode');

    // BroadcastPrefix приходит как "77 62 4d 53 45" — это СЫРОЙ префикс.
    // Эфирный префикс и команды считаются через get_rf_payload (Fastcon).
    final rawPrefix = data['BroadcastPrefix'];
    if (rawPrefix is! String) throw _invalidProduct;
    final rawClean = rawPrefix.replaceAll(RegExp(r'[\s:-]'), '');
    if (!RegExp(r'^(?:[0-9a-fA-F]{10}|[0-9a-fA-F]{16})$').hasMatch(rawClean)) {
      throw _invalidProduct;
    }
    final rawBytes = <int>[
      for (var i = 0; i + 1 < rawClean.length; i += 2)
        int.parse(rawClean.substring(i, i + 2), radix: 16),
    ];

    final pics = productImageUrl(data['Pics']);

    // Эфирный префикс из сырого (wbMSE → 6DB643CE97FE427C).
    final airPrefix = rawBytes.length == 5
        ? RfPayloadEncoder.airPrefixHex(rawBytes)
        : rawClean.toUpperCase();

    // Каналы: для 5-байтового сырого префикса считаем на лету,
    // иначе подбираем проверенное семейство по эфирному префиксу.
    final family = KnownDevices.byPrefix(airPrefix);
    final channels = rawBytes.length == 5
        ? KnownDevices.importedChannels(rawBytes, data['ClassicId'])
        : (family?.channels ??
              KnownDevices.channelsFromRawPrefix(KnownDevices.rawWbMse));

    return DeviceProfile(
      id: 'import-$barcode-${DateTime.now().millisecondsSinceEpoch}',
      barcode: barcode,
      name: name,
      localImagePath: pics,
      broadcastPrefixHex: airPrefix,
      // Company ID = 255 (0xFF) по декомпиляции 4.2.6, не 0xFFF0.
      manufacturerId: KnownDevices.companyId,
      channels: channels,
      createdAt: DateTime.now().toUtc(),
    );
  }

  static String? productImageUrl(Object? value) {
    if (value is List) {
      return value.map(productImageUrl).whereType<String>().firstOrNull;
    }
    if (value is! String || value.trim().isEmpty) return null;
    final raw = value.trim();
    if (raw.startsWith('[')) {
      try {
        return productImageUrl(jsonDecode(raw));
      } on FormatException {
        return null;
      }
    }
    final first = raw.split(RegExp(r'[,;]\s*(?=https?://)')).first;
    final uri = Uri.tryParse(first);
    if (uri == null) return null;
    final url = Uri.https('image.zlmicro.com', '/').resolveUri(uri);
    if (!['http', 'https'].contains(url.scheme) || url.host.isEmpty) {
      return null;
    }
    return url.host == 'image.zlmicro.com'
        ? url.replace(scheme: 'https').toString()
        : url.toString();
  }

  void dispose() => _client.close();
}

/// Ошибка импорта с сообщением для пользователя (ТЗ 6.1).
class ImportException implements Exception {
  const ImportException(this.message, {this.hint = '', this.retryable = false});

  final String message;
  final String hint;
  final bool retryable;

  @override
  String toString() => message;
}
