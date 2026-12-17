import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noctwave_app/core/storage/local_store.dart';
import 'package:noctwave_app/core/storage/settings_controller.dart';
import 'package:noctwave_app/features/devices/device_avatar.dart';
import 'package:noctwave_app/features/profile/profile_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('Фото собирается по диапазонам без пропусков', () async {
    final uri = Uri.https('image.zlmicro.com', '/item.png');
    final client = MockClient((request) async {
      final first = request.headers['range'] == 'bytes=0-12287';
      if (!first) expect(request.headers['range'], 'bytes=2-12289');
      return http.Response.bytes(
        first ? [1, 2] : [3, 4],
        206,
        headers: {'content-range': first ? 'bytes 0-1/4' : 'bytes 2-3/4'},
      );
    });
    expect(await downloadDeviceImage(client, uri), [1, 2, 3, 4]);
  });
  testWidgets('Редактор сохраняет все поля одновременно', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    await tester.pumpWidget(
      MaterialApp(home: ProfilePage(controller: SettingsController(store))),
    );
    await tester.tap(find.byTooltip('Редактировать профиль'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Лена');
    await tester.tap(find.text('Женский'));
    await tester.enterText(find.byType(TextFormField).last, '24');
    await tester.ensureVisible(find.text('Сохранить'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(find.text('Женский · 24 года'), findsOneWidget);
    expect(store.loadSettings().profileName, 'Лена');
    await tester.tap(find.text('О программе'));
    await tester.pumpAndSettle();
    expect(find.text('Лицензии'), findsOneWidget);
  });
}
