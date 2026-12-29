import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Finder _seat(int number) => find.byKey(ValueKey('seat-orientation-$number'));
Finder _life(int number) => find.byKey(ValueKey('player-life-$number'));
Finder _part(String kind, int number) =>
    find.byKey(ValueKey('player-$kind-$number'));

Future<void> _show(
  WidgetTester tester, {
  required int players,
  required Size size,
  required double scale,
}) async {
  SharedPreferences.setMockInitialValues({
    'miaugic.mesao.v1': jsonEncode({
      'table': {
        'startingLife': 40,
        'players': List.generate(
          players,
          (_) => {'life': 40, 'poison': 0, 'damage': <String, int>{}},
        ),
      },
      'undo': [],
    }),
  });
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
              disableAnimations: true,
            ),
            child: MiaugicMesaPage(fullTable: true, onOpenRules: () {}),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('four-seat preview keeps shared controls at the junction', (
    tester,
  ) async {
    await _show(tester, players: 4, size: const Size(900, 405), scale: 1);
    final toolbar = find.byKey(const ValueKey('mesa-shared-controls'));
    expect(tester.getCenter(toolbar), const Offset(450, 202.5));
    expect(tester.widget<RotatedBox>(_seat(1)).quarterTurns, 2);
    expect(tester.widget<RotatedBox>(_seat(3)).quarterTurns, 0);
    for (var i = 1; i <= 4; i++) {
      final name = find.byKey(ValueKey('mesa-player-drag-$i'));
      expect(name.hitTestable(), findsOneWidget);
      expect(
        find.descendant(of: name, matching: _part('details', i)),
        findsOneWidget,
      );
      for (final part in ['plus', 'minus', 'poison', 'commander']) {
        expect(_part(part, i).hitTestable(), findsOneWidget);
        expect(
          tester.getRect(_part(part, i)).overlaps(tester.getRect(toolbar)),
          isFalse,
        );
      }
    }
    await tester.tap(_part('plus', 3));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(_life(3)).data, '41');
    await tester.tap(find.byTooltip('Desfazer'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(_life(3)).data, '40');
    await tester.tap(find.byTooltip('Rolar dados'));
    await tester.pumpAndSettle();
    expect(find.text('d100'), findsOneWidget);
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    await tester.tap(_part('details', 3));
    await tester.pumpAndSettle();
    expect(find.text('Editar nome'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final players in [2, 3, 4, 5, 6]) {
    testWidgets('compact landscape remains usable at 2x: $players', (
      tester,
    ) async {
      await _show(
        tester,
        players: players,
        size: const Size(640, 320),
        scale: 2,
      );
      final toolbar = find.byKey(const ValueKey('mesa-shared-controls'));
      expect(toolbar, findsOneWidget);
      for (var i = 1; i <= players; i++) {
        for (final part in ['plus', 'minus', 'poison', 'commander']) {
          expect(_part(part, i).hitTestable(), findsOneWidget);
          expect(
            tester.getRect(_part(part, i)).overlaps(tester.getRect(toolbar)),
            isFalse,
          );
        }
      }
      expect(tester.takeException(), isNull);
    });
  }
}
