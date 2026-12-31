import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noctwave_app/core/ble/ble_advertiser.dart';
import 'package:noctwave_app/core/data/known_devices.dart';
import 'package:noctwave_app/core/models/device_profile.dart';
import 'package:noctwave_app/core/storage/local_store.dart';
import 'package:noctwave_app/core/theme/noctwave_theme.dart';
import 'package:noctwave_app/features/control/control_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'На узком экране отмена режимов не меняет профиль, меню не запускают ритм',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.open();
      final gateway = InMemoryBleAdvertiser();
      final family = KnownDevices.dualMotor();
      final device = DeviceProfile(
        id: 'one',
        name: 'AAGS079',
        broadcastPrefixHex: family.prefixHex,
        manufacturerId: 255,
        channels: family.channels,
      );
      await store.saveDevices([device]);
      await store.savePatterns([
        const RecordedPattern(
          id: 'r',
          name: 'Утро',
          deviceId: 'one',
          durationMs: 2000,
          events: [
            PatternEvent(atMs: 0, channelId: 'ch_vibe', cmdHex: 'E5157D'),
          ],
        ),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNoctwaveTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.7)),
            child: child!,
          ),
          home: ControlPage(
            device: device,
            store: store,
            gateway: gateway,
            initialMode: 'Ритмы',
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('Устройство'));
      await tap(find.text('Настроить режимы'));
      await tap(find.text('Показывать второй канал'));
      expect(find.text('Готово').hitTestable(), findsOneWidget);
      await tap(find.byTooltip('Закрыть'));
      expect(store.loadDevices().single.activeChannels, hasLength(2));
      await tap(find.text('1×'));
      await tap(find.text('1,5×'));
      expect(find.text('1,5×'), findsOneWidget);
      await tap(find.byTooltip('Меню ритма'));
      await tap(find.text('Переименовать'));
      await tester.enterText(find.byType(TextField), 'Вечер');
      await tap(find.text('Сохранить'));
      expect(store.loadPatterns().single.name, 'Вечер');
      expect(gateway.calls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
