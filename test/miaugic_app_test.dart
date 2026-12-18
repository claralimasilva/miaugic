import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('looking up an official rule does not reset the table', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const MiaugicApp());
    await tester.pumpAndSettle();
    final life = find.byKey(const ValueKey('player-life-1'));
    expect(tester.widget<Text>(life).data, '40');
    await tester.tap(find.byKey(const ValueKey('player-plus-1')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(life).data, '41');

    await tester.tap(find.byTooltip('Consultar regras'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('miaugic-rules-search')),
      'trample',
    );
    await tester.pumpAndSettle();
    expect(find.text('Atropelar'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Mesão'),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(life).data, '41');
    expect(tester.takeException(), isNull);
  });
}
