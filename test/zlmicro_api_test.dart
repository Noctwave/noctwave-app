import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noctwave_app/core/data/known_devices.dart';
import 'package:noctwave_app/core/models/device_profile.dart';
import 'package:noctwave_app/core/network/zlmicro_api.dart';

void main() {
  group('Автоимпорт по коду', () {
    Future<DeviceProfile> fetch(String body, {int status = 200}) {
      final api = ZlmicroApi(
        client: MockClient((_) async => http.Response(body, status)),
      );
      addTearDown(api.dispose);
      return api.fetchDevice('4923');
    }

    test(
      'принимает вложенный и плоский профиль, сырые и эфирные байты',
      () async {
        for (final body in [
          '{"data":{"BarCode":4923,"BroadcastPrefix":"77 62 4d 53 45"},"response":{"result":true}}',
          '{"BarCode":"4923","BroadcastPrefix":"6D:B6:43:CE:97:FE:42:7C"}',
          '{"data":{"BroadcastPrefix":"77624D5345"}}',
        ]) {
          final device = await fetch(body);
          expect(device.broadcastPrefixHex, '6DB643CE97FE427C');
          expect(device.barcode, '4923');
        }
      },
    );

    test('не подставляет стандартный профиль при ошибке каталога', () async {
      for (final body in [
        '<html>',
        '[]',
        '{}',
        '{"response":{"result":true},"data":[]}',
        '{"response":"ok","BroadcastPrefix":"77624D5345"}',
        '{"data":{"DeviceTitle":"AAGS079"}}',
        '{"BroadcastPrefix":"junk77624D5345"}',
        '{"BroadcastPrefix":"77624D53450"}',
        '{"BroadcastPrefix":7762405345}',
        '{"data":{"BarCode":"4924","BroadcastPrefix":"77624D5345"}}',
      ]) {
        await expectLater(
          fetch(body),
          throwsA(isA<ImportException>()),
          reason: body,
        );
      }
    });

    test('различает отрицательный ответ и временный сбой', () async {
      for (final (body, status, retryable) in [
        ('{"response":{"result":false}}', 200, false),
        ('', 503, true),
        ('{}', 200, true),
      ]) {
        await expectLater(
          fetch(body, status: status),
          throwsA(
            isA<ImportException>()
                .having((e) => e.hint, 'подсказка', isNotEmpty)
                .having((e) => e.retryable, 'повтор', retryable),
          ),
        );
      }
    });
  });

  test('ClassicId разделяет программы пульта и мощность', () {
    final raw = KnownDevices.rawWbMse;
    final single = KnownDevices.importedChannels(raw, [
      {'Id': 1},
    ]).single;
    expect(single.presets.first.cmdHex, KnownDevices.airCommand(raw, 1));
    expect(single.intensityStepsHex[1], KnownDevices.airCommand(raw, 0x11));
    final dual = KnownDevices.importedChannels(raw, [
      {'Id': '3'},
    ]);
    expect(dual.first.presets.last.cmdHex, KnownDevices.airCommand(raw, 0x39));
    expect(dual.last.presets.last.cmdHex, KnownDevices.airCommand(raw, 0x49));
    expect(
      dual.first.intensityStepsHex.last,
      KnownDevices.airCommand(raw, 0x33),
    );
  });

  group('CommandBytes — байты команд из декомпиля 4.2.6', () {
    test('режимы 1..9 = 0x11..0x19', () {
      expect(CommandBytes.mode(1), 0x11);
      expect(CommandBytes.mode(5), 0x15);
      expect(CommandBytes.mode(9), 0x19);
    });

    test('CH1 толчки = 0x30..0x39, CH2 вибрация = 0x40..0x49', () {
      expect(CommandBytes.stroke(0), 0x30);
      expect(CommandBytes.stroke(9), 0x39);
      expect(CommandBytes.vibe(0), 0x40);
      expect(CommandBytes.vibe(9), 0x49);
    });

    test('стоп = 0x00', () {
      expect(CommandBytes.stop, 0x00);
    });
  });

  group('KnownDevices — команды сверены с HCI-логами mcontrol', () {
    test('общий канал: стоп E5157D, режимы F41D7C..FC55F0 (0x11..0x19)', () {
      final steps = KnownDevices.stepsFor(KnownDevices.rawWbMse);
      expect(steps[0], 'E5157D'); // 0x00
      expect(steps[1], 'F41D7C'); // 0x11 — Mode 1 из OpenSpouse
      expect(steps[2], 'F7864E'); // 0x12
      expect(steps[9], 'FC55F0'); // 0x19 — Mode 9 из OpenSpouse
    });

    test('CH1 (толчки): D5964C..DC57D1 (0x30..0x39) — HCI-логи', () {
      expect(KnownDevices.strokeSteps[0], 'D5964C'); // 0x30 — стоп CH1
      expect(KnownDevices.strokeSteps[1], 'D41F5D'); // 0x31
      expect(KnownDevices.strokeSteps[9], 'DC57D1'); // 0x39
    });

    test('CH2 (вибрация): A5113F..ACD0A2 (0x40..0x49) — HCI-логи', () {
      expect(KnownDevices.vibeSteps[0], 'A5113F'); // 0x40 — стоп CH2
      expect(KnownDevices.vibeSteps[1], 'A4982E'); // 0x41
      expect(KnownDevices.vibeSteps[9], 'ACD0A2'); // 0x49
    });

    test('companyId = 255 (0xFF), не 0xFFF0', () {
      expect(KnownDevices.companyId, 255);
      expect(KnownDevices.all().every((f) => f.manufacturerId == 255), isTrue);
    });

    test('byPrefix находит семейства по эфирному префиксу', () {
      expect(KnownDevices.byPrefix('6db643ce97fe427c')?.id, 'single-6db6');
      expect(KnownDevices.byPrefix('6DB643CE97FE427C')?.id, 'single-6db6');
    });
  });

  group('ZlmicroApi.parseProductResponse — реальный формат ответа', () {
    // Живой ответ API для barcode 4923 (проверено запросом).
    final realResponse = jsonDecode('''
    {
      "data": {
        "Title": "1635",
        "DeviceTitle": "AAGS079",
        "BarCode": "4923",
        "BroadcastPrefix": "77 62 4d 53 45",
        "Pics": "https://image.zlmicro.com/images/product/20230608/20230608134458286.png",
        "IsPrecise": 1
      },
      "response": {"result": true, "errorCode": 10000}
    }
    ''') as Map<String, dynamic>;

    test('сырой префикс wbMSE → эфирный 6DB643CE97FE427C', () {
      final profile = ZlmicroApi.parseProductResponse('4923', realResponse);
      expect(profile.broadcastPrefixHex, '6DB643CE97FE427C');
      expect(profile.name, 'AAGS079');
    });

    test('канал содержит 9 режимов, посчитанных из 0x11..0x19', () {
      final profile = ZlmicroApi.parseProductResponse('4923', realResponse);
      final ch = profile.channels.single;
      expect(ch.intensityStepsHex.length, 10);
      expect(ch.stopCmdHex, 'E5157D');
      expect(ch.intensityStepsHex[1], 'F41D7C');
    });

    test('company ID профиля = 255', () {
      final profile = ZlmicroApi.parseProductResponse('4923', realResponse);
      expect(profile.manufacturerId, 255);
    });

    test('endpoint содержит все параметры запроса из ТЗ', () {
      final uri = ZlmicroApi.endpointFor('4923');
      expect(uri.host, 'lovespouse.zlmicro.com');
      expect(uri.queryParameters['a'], 'getproductdetail');
      expect(uri.queryParameters['barcode'], '4923');
      expect(uri.queryParameters['userid'], '-1');
    });
  });
}
