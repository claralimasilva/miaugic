import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_dice.dart';

void main() {
  testWidgets('dice choices roll individual uniform draws and sum', (
    tester,
  ) async {
    const seed = 17;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MesaDiceDialog(
            random: math.Random(seed),
            preload: (_, _) async => true,
          ),
        ),
      ),
    );
    for (final sides in [4, 6, 8, 10, 12, 20, 100]) {
      expect(find.text('d$sides'), findsOneWidget);
    }
    await tester.tap(find.text('d12'));
    await tester.pump();
    final plus = find.byWidgetPredicate(
      (widget) =>
          widget is IconButton &&
          widget.tooltip == 'Aumentar quantidade de dados',
    );
    await tester.tap(plus);
    await tester.pump();
    await tester.tap(plus);
    await tester.pump();
    final expectedRandom = math.Random(seed);
    final expected = List.generate(3, (_) => expectedRandom.nextInt(12) + 1);
    await tester.tap(find.text('Rolar'));
    await tester.pump();
    expect(find.byKey(const ValueKey('mesa-dice-total')), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('mesa-dice-total')), findsNothing);
    await tester.pumpAndSettle(const Duration(milliseconds: 400));
    for (final (index, value) in expected.indexed) {
      final chip = find.byKey(ValueKey('mesa-die-result-$index'));
      expect(
        find.descendant(of: chip, matching: find.text('$value')),
        findsOneWidget,
      );
    }
    expect(
      find.text('Total: ${expected.fold<int>(0, (sum, value) => sum + value)}'),
      findsOneWidget,
    );
    for (var i = 0; i < 8; i++) {
      if (tester.widget<IconButton>(plus).onPressed == null) break;
      await tester.tap(plus);
      await tester.pump();
    }
    expect(find.text('10 dados'), findsOneWidget);
    expect(tester.widget<IconButton>(plus).onPressed, isNull);
  });
  testWidgets('reduced motion returns the exact drawn face immediately', (
    tester,
  ) async {
    const seed = 21;
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: MesaDiceDialog(
            random: math.Random(seed),
            preload: (_, _) async => true,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Rolar'));
    await tester.pump();
    final value = math.Random(seed).nextInt(20) + 1;
    expect(find.text('Total: $value'), findsOneWidget);
    expect(find.byKey(const ValueKey('mesa-die-result-0')), findsOneWidget);
  });

  testWidgets('missing atlas uses immediate exact text fallback', (
    tester,
  ) async {
    const seed = 31;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MesaDiceDialog(
            random: math.Random(seed),
            preload: (_, _) async => false,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Rolar'));
    await tester.pumpAndSettle();
    final value = math.Random(seed).nextInt(20) + 1;
    expect(find.text('Total: $value'), findsOneWidget);
  });
}
