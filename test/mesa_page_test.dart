import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Finder _plus(int player) => find.byKey(ValueKey('player-plus-$player'));
Finder _minus(int player) => find.byKey(ValueKey('player-minus-$player'));
Finder _details(int player) => find.byKey(ValueKey('player-details-$player'));
Finder _life(int player) => find.byKey(ValueKey('player-life-$player'));
Finder _orientation(int player) =>
    find.byKey(ValueKey('seat-orientation-$player'));

String? _shownLife(WidgetTester tester, int player) =>
    tester.widget<Text>(_life(player)).data;

Future<void> _show(WidgetTester tester, {bool reduceMotion = false}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => reduceMotion
          ? MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            )
          : child!,
      home: Scaffold(
        body: Builder(
          builder: (context) => MiaugicMesaPage(
            onOpenRules: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const Scaffold(body: Text('Tela de regras')),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('dragging swaps visual places without changing logical players', (
    tester,
  ) async {
    await _show(tester);
    await _tap(tester, _minus(1));
    final first = tester.getCenter(_orientation(1));
    final third = tester.getCenter(_orientation(3));
    final turns = tester.widget<RotatedBox>(_orientation(3)).quarterTurns;
    final grip = find.byKey(const ValueKey('mesa-player-drag-1'));
    expect(grip.hitTestable(), findsOneWidget);
    final gesture = await tester.startGesture(tester.getCenter(grip));
    await tester.pump(const Duration(milliseconds: 600));
    final feedback = find.byKey(const ValueKey('mesa-player-drag-feedback-1'));
    expect(feedback, findsOneWidget);
    final material = find.descendant(
      of: feedback,
      matching: find.byType(Material),
    );
    expect(material, findsOneWidget);
    final initialElevation = tester.widget<Material>(material).elevation;
    await tester.pump(const Duration(milliseconds: 170));
    expect(tester.widget<Material>(material).elevation, 12);
    expect(initialElevation, lessThan(12));
    await gesture.moveTo(third);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(feedback, findsNothing);
    expect(tester.getCenter(_orientation(1)), third);
    expect(tester.getCenter(_orientation(3)), first);
    expect(tester.widget<RotatedBox>(_orientation(1)).quarterTurns, turns);
    expect(_shownLife(tester, 1), '39');
    expect(_shownLife(tester, 3), '40');
    await _tap(tester, find.byTooltip('Desfazer'));
    expect(_shownLife(tester, 1), '40');
    expect(tester.getCenter(_orientation(1)), third);
    final prefs = await SharedPreferences.getInstance();
    final data = jsonDecode(prefs.getString('miaugic.mesao.v1')!) as Map;
    expect(data['seatOrder'], [2, 1, 0, 3, 4, 5]);
    await tester.pumpWidget(const SizedBox.shrink());
    await _show(tester);
    expect(tester.getCenter(_orientation(1)), third);
    expect(tester.getCenter(_orientation(3)), first);
    expect(tester.takeException(), isNull);
  });

  testWidgets('background clears the recent life change without undoing it', (
    tester,
  ) async {
    await _show(tester);
    final badge = find.byKey(const ValueKey('player-life-streak-1'));
    await tester.tap(_minus(1));
    await tester.pump();
    expect(badge, findsOneWidget);
    expect(_shownLife(tester, 1), '39');

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(badge, findsNothing);
    expect(_shownLife(tester, 1), '39');

    await tester.tap(_minus(1));
    await tester.pump();
    expect(tester.widget<Text>(badge).data, '−1');
    await tester.pumpAndSettle(const Duration(seconds: 2));
  });

  testWidgets('life adjustment flashes per seat and sign, then expires', (
    tester,
  ) async {
    Finder badge(int player) =>
        find.byKey(ValueKey('player-life-streak-$player'));
    String? signed(int player) => tester.widget<Text>(badge(player)).data;
    await _show(tester);

    for (var amount = 1; amount <= 5; amount++) {
      if (amount == 1) {
        await tester.tap(_minus(1));
      } else {
        // The badge sits on the touch region, but must not eat rapid taps.
        await tester.tapAt(tester.getCenter(badge(1)));
      }
      await tester.pump(const Duration(milliseconds: 80));
      expect(signed(1), '−$amount');
      expect(_shownLife(tester, 1), '${40 - amount}');
    }

    await tester.tap(_plus(2));
    await tester.pump();
    expect(signed(2), '+1');
    expect(signed(1), '−5');
    await tester.tap(_plus(1));
    await tester.pump();
    expect(signed(1), '+1');
    expect(_shownLife(tester, 1), '36');

    await tester.pump(const Duration(milliseconds: 800));
    await tester.tap(_plus(1));
    await tester.pump();
    expect(signed(1), '+2');
    await tester.pump(const Duration(milliseconds: 700));
    expect(badge(2), findsNothing);
    expect(signed(1), '+2');

    await tester.pump(const Duration(milliseconds: 699));
    expect(signed(1), '+2');
    await tester.pump(const Duration(milliseconds: 2));
    expect(badge(1), findsNothing);
    expect(_shownLife(tester, 1), '37');
    expect(_shownLife(tester, 2), '41');

    await tester.longPress(_minus(1));
    await tester.pump();
    expect(signed(1), '−5');
    expect(_shownLife(tester, 1), '32');
    await _tap(tester, find.byTooltip('Desfazer'));
    expect(badge(1), findsNothing);
    expect(_shownLife(tester, 1), '37');

    await tester.tap(_plus(1));
    await tester.pump();
    expect(signed(1), '+1');
    await _tap(tester, find.byTooltip('Opções da mesa'));
    await _tap(tester, find.text('Configurar mesa'));
    expect(badge(1), findsNothing);
  });

  testWidgets('holding life steps repeats five, stops on release and cancel', (
    tester,
  ) async {
    await _show(tester);
    final badge = find.byKey(const ValueKey('player-life-streak-1'));
    final plus = await tester.startGesture(tester.getCenter(_plus(1)));
    await tester.pump(const Duration(milliseconds: 550));
    expect(_shownLife(tester, 1), '45');
    expect(tester.widget<Text>(badge).data, '+5');
    await tester.pump(const Duration(milliseconds: 500));
    expect(_shownLife(tester, 1), '45');
    await tester.pump(const Duration(milliseconds: 200));
    expect(_shownLife(tester, 1), '50');
    expect(tester.widget<Text>(badge).data, '+10');
    await tester.pump(const Duration(milliseconds: 700));
    expect(_shownLife(tester, 1), '55');
    expect(tester.widget<Text>(badge).data, '+15');
    await plus.up();
    await tester.pump(const Duration(seconds: 2));
    expect(_shownLife(tester, 1), '55');
    await tester.tap(_minus(1));
    await tester.pump();
    expect(_shownLife(tester, 1), '54');
    final minus = await tester.startGesture(tester.getCenter(_minus(1)));
    await tester.pump(const Duration(milliseconds: 550));
    expect(_shownLife(tester, 1), '49');
    expect(tester.widget<Text>(badge).data, '−5');
    await tester.pump(const Duration(milliseconds: 700));
    expect(_shownLife(tester, 1), '44');
    expect(tester.widget<Text>(badge).data, '−10');
    await minus.cancel();
    await tester.pump(const Duration(seconds: 2));
    expect(_shownLife(tester, 1), '44');
    await _tap(tester, find.byTooltip('Desfazer'));
    expect(_shownLife(tester, 1), '49');
    expect(_shownLife(tester, 2), '40');
  });

  testWidgets('holding stops once the player reaches zero', (tester) async {
    await _show(tester);
    final hold = await tester.startGesture(tester.getCenter(_minus(1)));
    await tester.pump(const Duration(milliseconds: 550));
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 700));
    }
    expect(find.byKey(const ValueKey('player-zero-life-1')), findsOneWidget);
    await hold.up();
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    final stored = jsonDecode(prefs.getString('miaugic.mesao.v1')!) as Map;
    expect(stored['table']['players'][0]['life'], 0);
    await _tap(tester, find.byTooltip('Desfazer'));
    expect(_shownLife(tester, 1), '5');
  });

  testWidgets('dice toolbar opens dialog without changing life', (
    tester,
  ) async {
    await _show(tester, reduceMotion: true);
    await _tap(tester, find.byTooltip('Rolar dados'));
    expect(find.text('d100'), findsOneWidget);
    await _tap(tester, find.text('Rolar'));
    expect(find.byKey(const ValueKey('mesa-dice-total')), findsOneWidget);
    await _tap(tester, find.text('Fechar'));
    expect(_shownLife(tester, 1), '40');
  });

  testWidgets(
    'direct card controls expose zeroes, sources and life correction',
    (tester) async {
      Finder marker(String kind) => find.byKey(ValueKey('player-$kind-3'));
      Finder stamp(String kind, String text) =>
          find.descendant(of: marker(kind), matching: find.text(text));

      await _show(tester);
      expect(stamp('poison', 'Veneno 0'), findsOneWidget);
      expect(stamp('commander', 'Comandante 0'), findsOneWidget);
      await _tap(tester, marker('poison'));
      expect(find.text('Veneno não altera a vida.'), findsOneWidget);
      expect(find.text('Dano de comandante recebido'), findsNothing);
      await _tap(tester, find.byTooltip('Aumentar Veneno'));
      expect(find.text('Vida: 40'), findsOneWidget);
      Navigator.of(tester.element(find.text('Vida: 40'))).pop();
      await tester.pumpAndSettle();
      expect(stamp('poison', 'Veneno 1'), findsOneWidget);

      await _tap(tester, marker('commander'));
      expect(find.text('Dano de comandante recebido'), findsOneWidget);
      expect(find.byTooltip('Aumentar Veneno'), findsNothing);
      await _tap(
        tester,
        find.byTooltip('Aumentar dano de comandante · Do jogador 1'),
      );
      expect(find.text('Vida: 39'), findsOneWidget);
      await _tap(
        tester,
        find.byTooltip('Aumentar dano de comandante · Do jogador 2'),
      );
      expect(find.text('Vida: 38'), findsOneWidget);
      await _tap(
        tester,
        find.byTooltip('Diminuir dano de comandante · Do jogador 1'),
      );
      expect(find.text('Vida: 39'), findsOneWidget);
      Navigator.of(tester.element(find.text('Vida: 39'))).pop();
      await tester.pumpAndSettle();
      expect(_shownLife(tester, 3), '39');
      expect(_shownLife(tester, 2), '40');
      expect(stamp('commander', 'Comandante 1'), findsOneWidget);

      await _tap(tester, find.byTooltip('Desfazer'));
      expect(_shownLife(tester, 3), '38');
      // Two separate sources with 1 each must never display as 2 from one.
      expect(stamp('commander', 'Comandante 1'), findsOneWidget);
      expect(stamp('poison', 'Veneno 1'), findsOneWidget);
    },
  );

  testWidgets(
    'starts at 40, modifies and undoes life, persists across routes',
    (tester) async {
      await _show(tester);
      for (var player = 1; player <= 4; player++) {
        expect(_shownLife(tester, player), '40');
        expect(
          tester.widget<RotatedBox>(_orientation(player)).quarterTurns,
          player <= 2 ? 2 : 0,
        );
      }
      await _tap(tester, _plus(1));
      expect(_shownLife(tester, 1), '41');
      await tester.longPress(_minus(1));
      await tester.pumpAndSettle();
      expect(_shownLife(tester, 1), '36');
      await _tap(tester, find.byTooltip('Desfazer'));
      expect(_shownLife(tester, 1), '41');
      await _tap(tester, find.byTooltip('Consultar regras'));
      expect(find.text('Tela de regras'), findsOneWidget);
      Navigator.of(tester.element(find.text('Tela de regras'))).pop();
      await tester.pumpAndSettle();
      expect(_shownLife(tester, 1), '41');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await _show(tester);
      expect(_shownLife(tester, 1), '41');
      await _tap(tester, find.byTooltip('Desfazer'));
      expect(_shownLife(tester, 1), '40');
    },
  );

  testWidgets(
    'commander elimination preserves life, survives reopening and is reversible',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'miaugic.mesao.v1': jsonEncode({
          'table': {
            'startingLife': 40,
            'players': [
              {'life': 40, 'poison': 0, 'damage': {}},
              {'life': 0, 'poison': 0, 'damage': {}},
              {
                'life': 19,
                'poison': 0,
                'damage': {'0': 20, '1': 1},
              },
              {'life': 0, 'poison': 0, 'damage': {}},
            ],
          },
          'sessionManaged': true,
          'sessionStartedAt': DateTime.now().toUtc().toIso8601String(),
          'eliminatedSeats': [1, 3],
        }),
      });
      final cue = find.byKey(const ValueKey('player-zero-life-3'));
      await _show(tester);
      expect(_shownLife(tester, 3), '19');
      expect(cue, findsNothing);
      await _tap(tester, find.byKey(const ValueKey('player-commander-3')));
      await _tap(
        tester,
        find.byTooltip('Aumentar dano de comandante · Do jogador 1'),
      );
      expect(find.text('Vida: 18'), findsOneWidget);
      expect(find.text('Eliminado por dano de comandante'), findsOneWidget);
      Navigator.of(tester.element(find.text('Vida: 18'))).pop();
      await tester.pumpAndSettle();
      expect(cue, findsOneWidget);
      expect(_shownLife(tester, 3), '18');
      final prefs = await SharedPreferences.getInstance();
      Map<String, dynamic> saved() =>
          jsonDecode(prefs.getString('miaugic.mesao.v1')!)
              as Map<String, dynamic>;
      expect(saved()['eliminatedSeats'], [1, 3, 2]);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await _show(tester);
      expect(cue, findsOneWidget);
      expect(_shownLife(tester, 3), '18');
      await _tap(tester, find.byTooltip('Resultados das partidas'));
      expect(find.text('Registrar vitória'), findsOneWidget);
      Navigator.of(tester.element(find.text('Registrar vitória'))).pop();
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Desfazer'));
      expect(cue, findsNothing);
      expect(_shownLife(tester, 3), '19');
      expect(saved()['eliminatedSeats'], [1, 3]);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets('tracks poison and distinct attackers and undoes atomic damage', (
    tester,
  ) async {
    await _show(tester);
    await _tap(tester, _details(3));
    await _tap(tester, find.byTooltip('Aumentar Veneno'));
    expect(find.text('Vida: 40'), findsOneWidget);
    await _tap(
      tester,
      find.byTooltip('Aumentar dano de comandante · Do jogador 1'),
    );
    expect(find.text('Vida: 39'), findsOneWidget);
    await _tap(
      tester,
      find.byTooltip('Aumentar dano de comandante · Do jogador 2'),
    );
    expect(find.text('Vida: 38'), findsOneWidget);
    await _tap(
      tester,
      find.byTooltip('Diminuir dano de comandante · Do jogador 1'),
    );
    expect(find.text('Vida: 39'), findsOneWidget);
    Navigator.of(tester.element(find.text('Vida: 39'))).pop();
    await tester.pumpAndSettle();
    expect(_shownLife(tester, 3), '39');
    expect(_shownLife(tester, 1), '40');
    await _tap(tester, find.byTooltip('Desfazer'));
    expect(_shownLife(tester, 3), '38');
    await _tap(tester, _details(3));
    final attackerOne = find.ancestor(
      of: find.text('Do jogador 1'),
      matching: find.byType(Row),
    );
    final attackerTwo = find.ancestor(
      of: find.text('Do jogador 2'),
      matching: find.byType(Row),
    );
    expect(
      find.descendant(of: attackerOne, matching: find.text('1')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: attackerTwo, matching: find.text('1')),
      findsOneWidget,
    );
  });

  testWidgets('six seats fit a narrow phone; reset clears undo', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _show(tester);
    await _tap(tester, find.byTooltip('Opções da mesa'));
    await _tap(tester, find.text('Configurar mesa'));
    await _tap(tester, find.widgetWithText(ChoiceChip, '6'));
    await tester.enterText(find.byType(TextField), '30');
    await _tap(tester, find.text('Aplicar'));
    expect(_shownLife(tester, 6), '30');
    expect(_shownLife(tester, 1), '30');
    expect(tester.getSize(_plus(6)).width, greaterThanOrEqualTo(44));
    expect(tester.takeException(), isNull);
    await _tap(tester, _plus(6));
    expect(_shownLife(tester, 6), '31');

    tester.view.physicalSize = const Size(568, 320);
    await tester.pumpAndSettle();
    expect(_shownLife(tester, 6), '31');
    expect(tester.takeException(), isNull);
    await _tap(tester, find.byTooltip('Opções da mesa'));
    await _tap(tester, find.text('Configurar mesa'));
    final reset = find.text('Reiniciar mesa');
    await tester.ensureVisible(reset);
    await _tap(tester, reset);
    await _tap(tester, find.widgetWithText(FilledButton, 'Reiniciar'));
    expect(_shownLife(tester, 6), '30');
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.undo_rounded),
          )
          .onPressed,
      isNull,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('invalid persisted entry falls back to playable local table', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'miaugic.mesao.v1': 'invalid'});
    await _show(tester);
    expect(_shownLife(tester, 2), '40');
    await _tap(tester, _minus(2));
    expect(_shownLife(tester, 2), '39');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('miaugic.mesao.v1'), contains('"life":39'));
  });
}
