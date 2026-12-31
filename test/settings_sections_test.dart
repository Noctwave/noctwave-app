import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noctwave_app/core/security/app_lock.dart';
import 'package:noctwave_app/core/storage/local_store.dart';
import 'package:noctwave_app/core/storage/settings_controller.dart';
import 'package:noctwave_app/core/theme/noctwave_theme.dart';
import 'package:noctwave_app/features/profile/settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Панель PIN сохраняет только совпадающие цифровые коды', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await tester.pumpWidget(
      MaterialApp(home: SettingsPage(controller: SettingsController(store))),
    );
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Вход и защита');
    await tap('Установить PIN');
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.first, '+123');
    await tester.enterText(fields.last, '+123');
    await tap('Сохранить');
    expect(find.text('Введи от 4 до 6 цифр'), findsOneWidget);
    await tester.enterText(fields.first, '0123');
    await tap('Сохранить');
    expect(find.text('Коды не совпадают'), findsOneWidget);
    expect(store.loadSettings().appPinHash, isNull);
    await tester.enterText(fields.last, '0123');
    await tap('Сохранить');
    expect(AppLock.verifyPin('0123', store.loadSettings().appPinHash!), isTrue);
    await tap('Изменить PIN');
    await tap('Отмена');
    expect(AppLock.verifyPin('0123', store.loadSettings().appPinHash!), isTrue);
    await tap('Отключить блокировку');
    expect(store.loadSettings().appPinHash, isNull);
  });

  testWidgets(
    'Разделы настроек сохраняют изменения и поддерживают возврат свайпом',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final store = await LocalStore.open();
      final controller = SettingsController(store);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildNoctwaveTheme().copyWith(platform: TargetPlatform.iOS),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.7)),
            child: child!,
          ),
          home: SettingsPage(controller: controller),
        ),
      );
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      expect(find.text('Разработчик'), findsNothing);
      expect(find.byType(SwitchListTile), findsNothing);
      await tap(find.text('Оформление'));
      await tap(find.text('Светлая'));
      await tap(find.byTooltip('Роза'));
      expect(store.loadSettings().themeMode, 'light');
      expect(store.loadSettings().accentColorValue, 0xFFF43F5E);
      await tester.dragFrom(const Offset(52, 250), const Offset(260, 0));
      await tester.pumpAndSettle();
      expect(find.text('Настройки'), findsOneWidget);

      for (final (title, content) in [
        ('Пульт и СТОП', 'СТОП по кнопке «−»'),
        ('Подключение ИИ', 'Провайдер'),
        ('Вход и защита', 'Установить PIN'),
        ('Резервные копии', 'Импорт базы из JSON'),
      ]) {
        await tap(find.text(title));
        expect(find.text(content), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Настройки'), findsOneWidget);
      }

      await controller.update(
        controller.settings.copyWith(debugModeEnabled: true),
      );
      await tester.pumpAndSettle();
      await tap(find.text('Разработчик'));
      await tap(find.text('Режим разработчика'));
      expect(find.text('Настройки'), findsOneWidget);
      expect(store.loadSettings().debugModeEnabled, isFalse);
      expect(find.text('Разработчик'), findsNothing);
    },
  );
}
