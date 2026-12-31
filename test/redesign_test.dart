import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:noctwave_app/core/ble/ble_advertiser.dart';
import 'package:noctwave_app/core/data/known_devices.dart';
import 'package:noctwave_app/core/models/device_profile.dart';
import 'package:noctwave_app/core/storage/local_store.dart';
import 'package:noctwave_app/core/theme/noctwave_theme.dart';
import 'package:noctwave_app/features/control/ai_mode.dart';
import 'package:noctwave_app/features/control/control_page.dart';
import 'package:noctwave_app/features/devices/devices_page.dart';

void main() {
  final device = DeviceProfile(
    id: 'one',
    name: 'AAGS079',
    barcode: '4923',
    broadcastPrefixHex: '6DB643CE97FE427C',
    manufacturerId: 255,
    channels: KnownDevices.importedChannels('wbMSE'.codeUnits, [
      {'Id': 3},
    ]),
  );

  void compact(WidgetTester tester) {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  testWidgets(
    'Быстрый доступ следует порядку и видимости режимов и открывает выбранный',
    (tester) async {
      compact(tester);
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.open();
      await store.saveDevices([
        DeviceProfile.fromJson(
          device.toJson()
            ..['modeOrder'] = ['Ритмы', 'ИИ-пилот', 'Пульт']
            ..['hiddenModes'] = ['Жест'],
        ),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNoctwaveTheme(),
          home: DevicesPage(store: store),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Ритмы'), findsOneWidget);
      expect(find.text('Жест'), findsNothing);
      expect(
        tester.getTopLeft(find.text('ИИ-пилот')).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('Пульт')).dy),
      );
      await tester.tap(find.text('Все'));
      await tester.pump();
      expect(find.text('Медиа'), findsOneWidget);
      expect(find.text('Жест'), findsNothing);
      await tester.ensureVisible(find.text('ИИ-пилот'));
      await tester.tap(find.text('ИИ-пилот'));
      await tester.pumpAndSettle();
      expect(find.byType(AiMode), findsOneWidget);
      expect(find.text('ИИ-пилот').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Выбор на двух каналах виден до STOP, открытие режима не посылает команд',
    (tester) async {
      compact(tester);
      final gateway = InMemoryBleAdvertiser();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNoctwaveTheme(colors: NoctwaveColors.light),
          home: ControlPage(device: device, gateway: gateway),
        ),
      );
      expect(gateway.calls, isEmpty);
      for (final channel in ['Канал 1', 'Канал 2']) {
        await tester.tap(find.text(channel));
        await tester.pump();
        await tester.tap(find.text('Скорость 1'));
        await tester.pump(const Duration(milliseconds: 280));
      }
      final marks = find.byWidgetPredicate(
        (w) => w is Icon && w.semanticLabel == 'Выбрана команда',
      );
      expect(marks, findsNWidgets(2));
      await tester.tap(find.text('СТОП'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(marks, findsNothing);
      expect(
        gateway.calls.where((c) => c['method'] == 'broadcastStop'),
        hasLength(2),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Пульт оставляет СТОП видимым с крупным шрифтом', (tester) async {
    compact(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNoctwaveTheme(accent: const Color(0xff84cc16)),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 568),
            textScaler: TextScaler.linear(1.7),
          ),
          child: ControlPage(device: device, gateway: InMemoryBleAdvertiser()),
        ),
      ),
    );
    expect(find.text('СТОП').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('Текст на акцентной кнопке сохраняет контраст при смене цвета', () {
    for (final value in [0xff84cc16, 0xffffffff, 0xff121212, 0xff6366f1]) {
      final scheme = buildNoctwaveTheme(accent: Color(value)).colorScheme;
      final a = scheme.primary.computeLuminance() + .05;
      final b = scheme.onPrimary.computeLuminance() + .05;
      expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5));
    }
  });
}
