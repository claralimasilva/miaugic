import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:miaugic/mesa_zero_life.dart';
import 'package:shared_preferences/shared_preferences.dart';

Finder _seat(String item, int seat) =>
    find.byKey(ValueKey('player-$item-$seat'));

Future<void> _setup(WidgetTester tester, {required bool landscape}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = landscape
      ? const Size(560, 320)
      : const Size(320, 568);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.7)),
            child: MiaugicMesaPage(fullTable: landscape, onOpenRules: () {}),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('each seat keeps a distinct playful line', () {
    expect({for (var i = 1; i <= 6; i++) mesaZeroLifePhrase(i)}, hasLength(6));
    expect(mesaZeroLifePhrase(1), 'ACABOU O SACHÊ');
  });

  test('the same seat cycles through all 18 phrases in successive games', () {
    final phrases = <String>{};
    for (var match = 0; match < 18; match++) {
      phrases.add(mesaZeroLifePhrase(1, match: match));
      final seats = <String>{};
      for (var seat = 1; seat <= 6; seat++) {
        seats.add(mesaZeroLifePhrase(seat, match: match));
      }
      expect(seats, hasLength(6));
    }
    expect(phrases, hasLength(18));
    expect(mesaZeroLifePhrase(1, match: 18), mesaZeroLifePhrase(1));
  });

  for (final landscape in [false, true]) {
    testWidgets('cue stays in the affected seat and clears: $landscape', (
      tester,
    ) async {
      final match = landscape ? 6 : 0;
      SharedPreferences.setMockInitialValues({
        'miaugic.mesao.v1':
            '{"table":{"startingLife":1,"match":$match,"players":['
            '{"life":1,"poison":0,"damage":{}},'
            '{"life":1,"poison":0,"damage":{}},'
            '{"life":1,"poison":0,"damage":{}},'
            '{"life":1,"poison":0,"damage":{}}'
            ']},"undo":[]}',
      });
      await _setup(tester, landscape: landscape);
      expect(find.byType(MesaZeroLifeCue), findsNothing);

      Finder oriented(int n) => find.byKey(ValueKey('seat-orientation-$n'));
      Color panelColor(int n) => tester
          .widget<Material>(
            find
                .descendant(of: oriented(n), matching: find.byType(Material))
                .first,
          )
          .color!;
      final affectedColor = panelColor(1);
      final otherColor = panelColor(2);
      final minus = _seat('minus', 1);
      final plus = _seat('plus', 1);
      await tester.tap(minus);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(_seat('life', 1)).data, '0');
      expect(tester.widget<Text>(_seat('life', 2)).data, '1');
      final cue = _seat('zero-life', 1);
      expect(cue, findsOneWidget);
      expect(find.byType(MesaZeroLifeCue), findsOneWidget);
      expect(find.descendant(of: oriented(1), matching: cue), findsOneWidget);
      expect(
        panelColor(1).computeLuminance(),
        lessThan(affectedColor.computeLuminance()),
      );
      expect(panelColor(2), otherColor);
      expect(_seat('poison', 1).hitTestable(), findsOneWidget);
      expect(_seat('commander', 1).hitTestable(), findsOneWidget);

      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(_seat('life', 1)).data, '1');
      expect(cue, findsNothing);
      expect(panelColor(1), affectedColor);
      await tester.tap(minus);
      await tester.pumpAndSettle();
      await tester.tap(minus);
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(_seat('life', 1)).data, '-1');
      expect(
        tester.widget<Text>(cue).data!.replaceAll("\n", " "),
        mesaZeroLifePhrase(1, match: match),
      );
      final recovery = await tester.startGesture(tester.getCenter(plus));
      await tester.pump(const Duration(milliseconds: 550));
      expect(tester.widget<Text>(_seat('life', 1)).data, '4');
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.widget<Text>(_seat('life', 1)).data, '4');
      await recovery.up();
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(_seat('life', 1)).data, '4');
      expect(cue, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
