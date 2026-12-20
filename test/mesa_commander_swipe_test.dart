import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('lateral commander table preserves the vertical profile swipe', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'miaugic.mesao.v1': jsonEncode({
        'table': {
          'startingLife': 40,
          'players': [
            for (var i = 0; i < 4; i++)
              {'life': 40, 'poison': 0, 'damage': <String, int>{}},
          ],
        },
        'partnerSeats': [3],
      }),
    });
    final target = find.byKey(const ValueKey('player-life-3'));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MiaugicMesaPage(onOpenRules: () {})),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(target, const Offset(0, -80));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('mesa-seat-profile-3')), findsOneWidget);
    expect(find.text('DANO QUE VOCÊ RECEBEU'), findsNothing);
    await tester.drag(
      find.byKey(const ValueKey('mesa-seat-profile-3')),
      const Offset(0, -80),
    );
    await tester.pumpAndSettle();

    await tester.drag(target, const Offset(80, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final commanderTitle = find.text('DANO QUE VOCÊ RECEBEU');
    final duringSlide = tester.getCenter(commanderTitle).dx;
    await tester.pumpAndSettle();
    expect(commanderTitle, findsOneWidget);
    expect(duringSlide, isNot(tester.getCenter(commanderTitle).dx));
    expect(
      find.byKey(const ValueKey('mesa-commander-plus-3-primary')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('mesa-commander-plus-4-primary')),
    );
    await tester.tap(
      find.byKey(const ValueKey('mesa-commander-plus-4-partner')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Voltar ao jogo'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(target).data, '38');
    await tester.tap(find.byTooltip('Desfazer'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(target).data, '39');
  });
}
