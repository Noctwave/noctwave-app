import 'dart:async';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:noctwave_app/core/storage/local_store.dart';
import 'package:noctwave_app/core/theme/noctwave_theme.dart';
import 'package:noctwave_app/features/devices/add_device_page.dart';
import 'package:noctwave_app/features/devices/devices_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailedWrite extends Fake implements SharedPreferences {
  String? cached;
  @override
  String? getString(String key) => cached;
  @override
  Future<bool> setString(String key, String value) async {
    cached = value;
    return false;
  }

  @override
  Future<void> reload() async {
    cached = null;
  }
}

class _DeniedCamera extends MobileScannerPlatform {
  int starts = 0;
  @override
  Stream<BarcodeCapture?> get barcodesStream => const Stream.empty();
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    starts++;
    throw const MobileScannerException(
      errorCode: MobileScannerErrorCode.permissionDenied,
    );
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  // Не переносим Future каталога из FakeAsync предыдущего теста.
  tearDown(() => rootBundle.evict('assets/builtin_devices.json'));

  testWidgets('Ошибка записи оставляет код и не показывает ложный успех', (
    tester,
  ) async {
    final store = LocalStore(_FailedWrite());
    await http.runWithClient(
      () async {
        await tester.pumpWidget(MaterialApp(home: DevicesPage(store: store)));
        await tester.tap(find.text('Добавить устройство'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ввести код'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '4923');
        await tester.tap(find.text('Найти и добавить'));
        await tester.pumpAndSettle();
        expect(find.text('Не удалось сохранить устройство'), findsOneWidget);
        expect(find.text('4923'), findsOneWidget);
        expect(store.loadDevices(), isEmpty);
        expect(find.byType(SnackBar), findsNothing);
      },
      () => MockClient(
        (req) async => http.Response('{"BroadcastPrefix":"77624D5345"}', 200),
      ),
    );
  });

  testWidgets('QR добавляет одну модель, при сбое повтор не требует камеры', (
    tester,
  ) async {
    final previous = MobileScannerPlatform.instance;
    final camera = _DeniedCamera();
    MobileScannerPlatform.instance = camera;
    addTearDown(() => MobileScannerPlatform.instance = previous);
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    final requests = <String>[];
    final catalog = MockClient((req) async {
      requests.add(req.url.queryParameters['barcode']!);
      return requests.length == 1
          ? http.Response('', 503)
          : http.Response(
              '{"data":{"BarCode":"4923","BroadcastPrefix":"77624D5345"}}',
              200,
            );
    });
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(home: DevicesPage(store: store)));
      await tester.tap(find.text('Добавить устройство'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сканировать QR-код'));
      await tester.pumpAndSettle();
      final detect = tester
          .widget<MobileScanner>(find.byType(MobileScanner))
          .onDetect!;
      const capture = BarcodeCapture(
        barcodes: [
          Barcode(
            format: BarcodeFormat.qrCode,
            rawValue: 'https://example.test/2?barcode=4923&id=0',
          ),
        ],
      );
      detect(capture);
      detect(capture);
      await tester.pumpAndSettle();
      expect(find.text('Каталог недоступен'), findsOneWidget);
      expect(store.loadDevices(), isEmpty);
      await tester.tap(find.text('Повторить поиск'));
      await tester.pumpAndSettle();
      expect(requests, ['4923', '4923']);
      expect(store.loadDevices().single.barcode, '4923');
      expect(camera.starts, 1);
      expect(find.byType(BottomSheet), findsNothing);
    }, () => catalog);
  });

  testWidgets('Ответ после закрытия панели не добавляет профиль', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    final response = Completer<http.Response>();
    var started = false;
    final catalog = MockClient((req) {
      started = true;
      return response.future;
    });
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(home: DevicesPage(store: store)));
      await tester.tap(find.text('Добавить устройство'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ввести код'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '4923');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(started, isTrue);
      expect(find.text('Ищем модель…'), findsOneWidget);
      await tester.tap(find.byTooltip('Закрыть'));
      response.complete(http.Response('{"BroadcastPrefix":"77624D5345"}', 200));
      await tester.pumpAndSettle();
      expect(store.loadDevices(), isEmpty);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('Добавить устройство'), findsOneWidget);
    }, () => catalog);
  });

  testWidgets('При ошибке можно перейти к ручному профилю и сохранить его', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNoctwaveTheme(colors: NoctwaveColors.light),
        home: DevicesPage(store: store),
      ),
    );
    await tester.tap(find.text('Добавить устройство'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ввести код'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'bad');
    await tester.tap(find.text('Найти и добавить'));
    await tester.pumpAndSettle();
    expect(find.text('Проверь код'), findsOneWidget);
    await tester.tap(find.text('Выбрать вручную'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, -460));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Мой профиль');
    await tester.enterText(find.byType(TextField).last, '123');
    final create = find.text('Создать пустой профиль');
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(store.loadDevices(), isEmpty);
    expect(find.textContaining('Введи 16'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '6db643ce97fe427c');
    await tester.pumpAndSettle();
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(store.loadDevices().single.broadcastPrefixHex, '6DB643CE97FE427C');
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Мой профиль'), findsOneWidget);
  });

  testWidgets('Номер после QR можно исправить, модель добавляется сразу', (
    tester,
  ) async {
    final previous = MobileScannerPlatform.instance;
    MobileScannerPlatform.instance = _DeniedCamera();
    addTearDown(() => MobileScannerPlatform.instance = previous);
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    final requests = <String>[];
    final catalog = MockClient((req) async {
      final code = req.url.queryParameters['barcode']!;
      requests.add(code);
      return http.Response(
        code == '4923'
            ? '{"data":{"DeviceTitle":"AAGS079","BroadcastPrefix":"77 62 4d 53 45"}}'
            : '{"response":{"result":false}}',
        200,
      );
    });
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(home: DevicesPage(store: store)));
      await tester.tap(find.text('Добавить устройство'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сканировать QR-код'));
      await tester.pumpAndSettle();
      final detect = tester
          .widget<MobileScanner>(find.byType(MobileScanner))
          .onDetect!;
      const scan = BarcodeCapture(
        barcodes: [Barcode(format: BarcodeFormat.qrCode, rawValue: '4920')],
      );
      detect(scan);
      detect(scan);
      await tester.pumpAndSettle();
      expect(requests, ['4920']);
      await tester.tap(find.text('Исправить код'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '4920',
      );
      await tester.enterText(find.byType(TextField), '4923');
      await tester.tap(find.text('Найти и добавить'));
      await tester.pumpAndSettle();
      expect(requests, ['4920', '4923']);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Добавлено · AAGS079'), findsOneWidget);
      expect(store.loadDevices().single.barcode, '4923');
      expect(find.text('AAGS079'), findsOneWidget);
    }, () => catalog);
  });

  testWidgets(
    'Ввод и каталог не включают камеру, QR открывает сканер без клавиатуры',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final previous = MobileScannerPlatform.instance;
      final camera = _DeniedCamera();
      MobileScannerPlatform.instance = camera;
      addTearDown(() => MobileScannerPlatform.instance = previous);
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.open();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNoctwaveTheme(),
          home: DevicesPage(store: store),
        ),
      );

      Future<void> tap(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Добавить устройство');
      await tap('Ввести код');
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.byType(MobileScanner), findsNothing);
      await tap('Найти и добавить');
      expect(find.text('Введи код с коробки'), findsOneWidget);
      await tester.tap(find.byTooltip('Закрыть'));
      await tester.pumpAndSettle();
      await tap('Добавить устройство');
      await tap('Выбрать вручную');
      expect(find.byType(AddDevicePage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Закрыть'));
      await tester.pumpAndSettle();
      expect(camera.starts, 0);

      await tap('Добавить устройство');
      await tap('Сканировать QR-код');
      expect(camera.starts, 1);
      expect(find.byType(MobileScanner), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(find.textContaining('Разреши доступ'), findsOneWidget);
      await tap('Ввести код вручную');
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(MobileScanner), findsNothing);
      expect(store.loadDevices(), isEmpty);
      await tester.tap(find.byTooltip('Закрыть'));
      await tester.pumpAndSettle();
    },
  );
}
