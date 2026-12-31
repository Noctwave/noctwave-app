import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:noctwave_app/features/community.dart';

void main() {
  testWidgets('Гость сохраняет ритм, оценка и публикация требуют входа', (
    t,
  ) async {
    var calls = 0;
    await t.pumpWidget(
      MaterialApp(home: CommunityPage(nick: null, account: () => calls++)),
    );
    await t.tap(find.byTooltip('Сохранить').first);
    await t.pumpAndSettle();
    expect(calls, 0);
    await t.tap(find.text('Сохранённое'));
    await t.pumpAndSettle();
    expect(find.text('Бархатная волна'), findsOneWidget);
    expect(find.text('Пульс города'), findsNothing);
    await t.tap(find.byTooltip('Не нравится'));
    await t.tap(find.byTooltip('Опубликовать'));
    expect(calls, 2);
  });
}
