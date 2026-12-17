import 'package:noctwave_app/core/network/ai_plan.dart';
import 'package:noctwave_app/features/control/ai_mode.dart';
import 'package:noctwave_app/features/devices/devices_page.dart';
import 'package:noctwave_app/core/theme/noctwave_theme.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:noctwave_app/core/data/known_devices.dart';
import 'package:noctwave_app/core/network/zlmicro_api.dart';
import 'package:noctwave_app/core/storage/local_store.dart';
import 'package:noctwave_app/features/control/gesture_mode.dart';
import 'package:noctwave_app/features/devices/device_avatar.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noctwave_app/core/ble/ble_advertiser.dart';
import 'package:noctwave_app/core/models/device_profile.dart';
import 'package:noctwave_app/features/control/control_page.dart';

void main() {
  const demoDevice = DeviceProfile(
    id: 'demo-1',
    name: 'Модель #4923',
    broadcastPrefixHex: '6DB643CE97FE427C',
    manufacturerId: 65520,
    channels: <DeviceChannel>[
      DeviceChannel(
        id: 'ch_vibe',
        name: 'Вибрация',
        type: ChannelType.vibrate,
        stopCmdHex: 'E5157D',
        intensityStepsHex: <String>['E5157D', 'F41D7C', 'F7864E', 'E68E4F'],
        presets: <PresetCommand>[
          PresetCommand(id: 'p1', label: 'Слабо', cmdHex: 'F41D7C'),
        ],
      ),
    ],
  );

  testWidgets('СТОП отключает сенсор до явного включения', (tester) async {
    final source = StreamController<(double, double, double)>.broadcast();
    addTearDown(source.close);
    final gateway = _NoopGateway();
    final device = DeviceProfile.fromJson(
      demoDevice.toJson()..['modeOrder'] = ['Сенсоры'],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ControlPage(
          device: device,
          gateway: gateway,
          accelerometerEvents: source.stream,
        ),
      ),
    );
    expect(source.hasListener, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    source.add((0, 0, 9.8));
    source.add((0, 0, 30));
    await tester.pump(const Duration(milliseconds: 400));
    expect(gateway.commands, isNotEmpty);
    await tester.tap(find.text('СТОП'));
    source.add((0, 0, 40));
    await tester.pump();
    expect(source.hasListener, isFalse);
    final count = gateway.commands.length;
    source.add((0, 0, 80));
    await tester.pump(const Duration(seconds: 3));
    expect(gateway.commands.length, count);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(source.hasListener, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Замок держит автопилот, СТОП прекращает его до нового запуска', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = DeviceProfile.fromJson(
      demoDevice.toJson()..['modeOrder'] = ['Автопилот'],
    );
    final gateway = _NoopGateway();
    await tester.pumpWidget(
      MaterialApp(
        home: ControlPage(device: device, gateway: gateway),
      ),
    );
    await tester.ensureVisible(find.text('Запустить автопилот'));
    await tester.pump();
    await tester.tap(find.text('Запустить автопилот'));
    await tester.pump(const Duration(milliseconds: 650));
    expect(gateway.commands, isNotEmpty);
    await tester.tap(find.byTooltip('Блокировка касаний'));
    await tester.pump();
    expect(find.text('Идёт передача'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('locked-stop')));
    await tester.pump();
    expect(find.text('Передача остановлена'), findsOneWidget);
    final count = gateway.commands.length;
    await tester.pump(const Duration(seconds: 4));
    expect(gateway.commands.length, count);
    final hold = find.byKey(const ValueKey('unlock-hold'));
    await tester.tap(hold);
    await tester.pump();
    expect(hold, findsOneWidget);
    final finger = await tester.startGesture(tester.getCenter(hold));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1300));
    await finger.up();
    await tester.pumpAndSettle();
    expect(hold, findsNothing);
    expect(find.text('Запустить автопилот'), findsOneWidget);
    expect(gateway.commands.length, count);
  });

  testWidgets('Квадратные карточки на компактном экране', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await store.saveDevices([demoDevice]);
    await tester.pumpWidget(MaterialApp(home: DevicesPage(store: store)));
    final size = tester.getSize(find.byType(Card).first);
    expect(size.width, size.height);
  });

  testWidgets('ИИ-пилот выводит шаги и оставляет план после сеанса', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AiConnection.current = AiConnection(
      Uri.https('example.org', '/v1'),
      'Test',
      '',
    );
    addTearDown(() => AiConnection.current = null);
    final calls = <String>[];
    final stream = StreamController<AiStep>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AiMode(
            deviceId: 'test',
            store: null,
            channels: demoDevice.channels,
            send: (_, cmd) => calls.add(cmd),
            stop: () => calls.add('stop'),
            generateSteps: (_, _, _, _, _) => stream.stream,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Сгенерировать'));
    stream.add((button: 1, seconds: 2));
    await tester.pump();
    await tester.pump();
    expect(find.text('Добавлено №1 · 2 с'), findsOneWidget);
    stream.add((button: 1, seconds: 1));
    await stream.close();
    await tester.pumpAndSettle();
    expect(find.text('3 / 30 с'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.text('Все шаги · 2'));
    await tester.pump();
    expect(find.text('Кнопка №1'), findsNWidgets(2));
    await tester.tap(find.text('Запустить план'));
    await tester.pump();
    expect(find.text('Шаг 1 из 2 · 2 с'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('Шаг 2 из 2 · 1 с'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(calls.last, 'stop');
    expect(find.text('Повторить'), findsOneWidget);
  });

  testWidgets('ИИ-пилот восстанавливает черновик после пересоздания', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    Widget page() => MaterialApp(
      home: Scaffold(
        body: AiMode(
          deviceId: demoDevice.id,
          store: store,
          channels: demoDevice.channels,
          send: (_, _) {},
          stop: () {},
        ),
      ),
    );
    await tester.pumpWidget(page());
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('№2'));
    await tester.enterText(find.byType(TextField), 'Плавная смена');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, '№1'));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page());
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'Плавная смена',
    );
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilterChip>(find.widgetWithText(FilterChip, '№2')).selected,
      isTrue,
    );
    expect(
      tester.widget<FilterChip>(find.widgetWithText(FilterChip, '№1')).selected,
      isFalse,
    );
  });
  testWidgets('Второй канал можно скрыть без потери профиля', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    final device = ZlmicroApi.parseProductResponse('4923', {
      'BroadcastPrefix': '77624d5345',
      'ClassicId': [
        {'Id': 3},
      ],
    });
    await store.saveDevices([device]);
    await tester.pumpWidget(
      MaterialApp(
        home: ControlPage(
          device: device,
          store: store,
          gateway: _NoopGateway(),
        ),
      ),
    );
    expect(find.text('Канал 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Устройство'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Настроить режимы'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Показывать второй канал'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Готово'));
    await tester.pumpAndSettle();
    final saved = store.loadDevices().single;
    expect(saved.channels.length, 2);
    expect(saved.activeChannels.length, 1);
    expect(find.text('Канал 2'), findsNothing);
  });

  testWidgets(
    'Жест двух каналов помещается на узком экране и сохраняет обе команды',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.open();
      final device = DeviceProfile.fromJson(
        demoDevice.toJson()
          ..['channels'] = KnownDevices.dualMotor().channels
              .map((c) => c.toJson())
              .toList()
          ..['modeOrder'] = ['Жест'],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ControlPage(
            device: device,
            store: store,
            gateway: _NoopGateway(),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('gesture-pad')));
      await tester.pump();
      await tester.tap(find.byTooltip('Сохранить в ритмы'));
      await tester.pumpAndSettle();
      final saved = store.loadPatterns().single;
      for (final ch in device.channels) {
        final events = saved.events.where((e) => e.channelId == ch.id);
        expect(events.first.cmdHex, ch.intensityStepsHex[1]);
        expect(events.last.cmdHex, ch.stopCmdHex);
      }
    },
  );

  test('Радиус даёт десять ступеней независимо от направления', () {
    const size = Size(200, 400);
    for (var i = 0; i < 10; i++) {
      expect(radialGear(Offset(100 + i * 10, 200), size), i + 1);
      expect(radialGear(Offset(100, 200 - i * 10), size), i + 1);
    }
    expect(radialGear(Offset.zero, size), 10);
  });

  test('Фото из списка и белый фон вокруг замкнутого контура', () {
    expect(
      ZlmicroApi.productImageUrl('["", "/images/item.png"]'),
      'https://image.zlmicro.com/images/item.png',
    );
    expect(ZlmicroApi.productImageUrl('file:///private'), isNull);
    final pixels = Uint8List.fromList([
      for (var i = 0; i < 25; i++)
        if ([7, 11, 13, 17].contains(i)) ...[
          0,
          0,
          0,
          255,
        ] else ...[
          255,
          255,
          255,
          255,
        ],
    ]);
    clearWhiteBorder(pixels, 5);
    expect(pixels[3], 0);
    expect(pixels[12 * 4 + 3], 255);
  });

  testWidgets('Жест отправляет 11 и 20, отпускание и СТОП завершают передачу', (
    tester,
  ) async {
    final gateway = _NoopGateway();
    final device = ZlmicroApi.parseProductResponse('123', {
      'BroadcastPrefix': '77624d5345',
    });
    await tester.pumpWidget(
      MaterialApp(
        home: ControlPage(device: device, gateway: gateway),
      ),
    );
    await tester.tap(find.text('Жест'));
    await tester.pumpAndSettle();
    final pad = find.byKey(const ValueKey('gesture-pad'));
    final finger = await tester.startGesture(tester.getCenter(pad));
    await tester.pump(const Duration(milliseconds: 300));
    expect(gateway.commands.first, KnownDevices.allSteps[1]);
    await finger.moveTo(tester.getTopLeft(pad) + const Offset(3, 3));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      gateway.commands.last,
      KnownDevices.airCommand(KnownDevices.rawWbMse, 0x20),
    );
    await finger.up();
    await tester.pump();
    expect(gateway.stops, 1);
    await tester.tap(find.text('Повтор'));
    await tester.pump();
    await tester.tap(find.text('СТОП'));
    await tester.pump();
    final count = gateway.commands.length;
    await tester.pump(const Duration(seconds: 2));
    expect(gateway.commands.length, count);
    expect(gateway.stops, 2);
  });

  testWidgets('Порядок и видимость сохраняются в профиле устройства', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await store.saveDevices([demoDevice]);
    await tester.pumpWidget(
      MaterialApp(
        home: ControlPage(
          device: demoDevice,
          store: store,
          gateway: _NoopGateway(),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Устройство'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Настроить режимы'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    await tester.drag(
      find.byIcon(Icons.drag_handle).at(1),
      const Offset(0, 95),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Готово'));
    await tester.pumpAndSettle();
    expect(store.loadDevices().single.hiddenModes, ['Пульт']);
    expect(store.loadDevices().single.modeOrder[1], 'Ритмы');
    expect(find.text('Пульт'), findsNothing);
  });

  testWidgets('Боковой свайп iOS закрывает пульт и останавливает передачу', (
    tester,
  ) async {
    final gateway = _NoopGateway();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNoctwaveTheme().copyWith(platform: TargetPlatform.iOS),
        home: Builder(
          builder: (ctx) => Center(
            child: TextButton(
              onPressed: () => Navigator.of(ctx).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      ControlPage(device: demoDevice, gateway: gateway),
                ),
              ),
              child: const Text('Открыть'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Режим 1'));
    await tester.pump();
    await tester.dragFrom(const Offset(52, 250), const Offset(700, 0));
    await tester.pumpAndSettle();
    expect(find.text('Открыть'), findsOneWidget);
    expect(gateway.stops, 1);
  });

  testWidgets('Экран управления рисует док TX · REC · СТОП и плитки режимов', (
    WidgetTester tester,
  ) async {
    final gateway = _NoopGateway();
    await tester.pumpWidget(
      MaterialApp(
        home: ControlPage(device: demoDevice, gateway: gateway),
      ),
    );

    expect(find.text('REC'), findsOneWidget);
    expect(find.text('СТОП'), findsOneWidget);
    expect(find.text('TX'), findsOneWidget);
    expect(find.text('Максимум'), findsNothing);
    expect(find.text('Режим 1'), findsOneWidget);
  });

  testWidgets('Экран управления без каналов показывает заглушку', (
    WidgetTester tester,
  ) async {
    const emptyDevice = DeviceProfile(
      id: 'demo-2',
      name: 'Пустое',
      broadcastPrefixHex: '6DB643CE97FE427C',
      manufacturerId: 65520,
      channels: <DeviceChannel>[],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ControlPage(device: emptyDevice, gateway: _NoopGateway()),
      ),
    );
    expect(find.text('У устройства нет каналов'), findsOneWidget);
  });
}

/// Заглушка-шлюз для widget-тестов: не трогает MethodChannel.
class _NoopGateway implements BleAdvertiserGateway {
  final commands = <String>[];
  int stops = 0;
  @override
  Future<void> broadcastCommand({
    required String prefixHex,
    required String commandHex,
    required int manufacturerId,
    required int durationMs,
  }) async {
    commands.add(commandHex);
  }

  @override
  Future<void> broadcastStop({
    required String prefixHex,
    required String stopHex,
    required int manufacturerId,
    required int durationMs,
  }) async {
    stops++;
  }

  @override
  Future<BluetoothAdapterState> getBluetoothState() async =>
      BluetoothAdapterState.ready;

  @override
  Future<Map<String, Object>> previewEncodedPacket({
    required String prefixHex,
    required String commandHex,
  }) async => const <String, Object>{};

  @override
  Future<void> stopAdvertising() async {}
}
