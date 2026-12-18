import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_history.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _mount(WidgetTester tester, {bool fullTable = false}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MiaugicMesaPage(onOpenRules: () {}, fullTable: fullTable),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester, Finder finder) async {
  Navigator.of(tester.element(finder)).pop();
  await tester.pumpAndSettle();
}

Future<void> _history(WidgetTester tester) =>
    _tap(tester, find.byTooltip('Histórico da mesa'));

Finder _seatControl(String name, int n) =>
    find.byKey(ValueKey('player-$name-$n'));

String? _life(WidgetTester tester, int n) =>
    tester.widget<Text>(_seatControl('life', n)).data;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('oldest entries can be trimmed without altering retained originals', () {
    final history = MesaHistory();
    final now = DateTime.utc(2026, 12, 19);
    for (var i = 0; i <= MesaHistory.limit; i++) {
      history.add(
        MesaHistoryEntry(
          kind: MesaHistoryKind.life,
          at: now,
          player: 2,
          before: i,
          after: i + 1,
        ),
      );
    }
    final reopened = MesaHistory()
      ..restore(history.toJson(), truncated: history.truncated);
    expect(reopened.truncated, true);
    expect(reopened.length, MesaHistory.limit);
    expect(reopened.newestFirst.first.before, MesaHistory.limit);
    expect(reopened.newestFirst.last.before, 1);
  });

  test(
    'partner labels survive saved history and reversal, including old entries',
    () {
      final now = DateTime.utc(2026, 12, 19);
      final partner = MesaHistoryEntry(
        kind: MesaHistoryKind.commander,
        at: now,
        player: 3,
        attacker: 2,
        commanderPartner: true,
        before: 8,
        after: 9,
        lifeBefore: 21,
        lifeAfter: 20,
      );
      final restored = MesaHistoryEntry.fromJson(partner.toJson());
      expect(restored.title, 'Jogador 3 · Parceiro do jogador 2');
      final reversed = restored.reversedAt(now);
      expect(reversed.title, 'Desfeito: Jogador 3 · Parceiro do jogador 2');
      expect(reversed.commanderPartner, isTrue);
      expect(
        (
          reversed.before,
          reversed.after,
          reversed.lifeBefore,
          reversed.lifeAfter,
        ),
        (9, 8, 20, 21),
      );

      final legacy = partner.toJson()..remove('commanderPartner');
      final primary = MesaHistoryEntry.fromJson(legacy);
      expect(primary.title, 'Jogador 3 · Comandante do jogador 2');
      expect(primary.commanderPartner, isFalse);
      expect(primary.toJson().containsKey('commanderPartner'), isFalse);
    },
  );

  testWidgets('direct life, poison, commander and undo persist in history', (
    tester,
  ) async {
    await _mount(tester);
    await _history(tester);
    expect(find.text('Ainda não há alterações registradas.'), findsOneWidget);
    await _close(tester, find.text('Histórico da mesa'));

    await tester.longPress(_seatControl('minus', 3));
    await tester.pumpAndSettle();
    await _tap(tester, _seatControl('poison', 3));
    await _tap(tester, find.byTooltip('Diminuir Veneno'));
    await _tap(tester, find.byTooltip('Aumentar Veneno'));
    await _close(tester, find.text('Veneno não altera a vida.'));
    await _tap(tester, _seatControl('commander', 3));
    await _tap(
      tester,
      find.byTooltip('Aumentar dano de comandante · Do jogador 2'),
    );
    await _close(tester, find.text('Dano de comandante recebido'));
    expect(_life(tester, 3), '34');

    // Restore both the table and the action snapshots before undoing.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await _mount(tester);
    expect(_life(tester, 3), '34');
    await _tap(tester, find.byTooltip('Desfazer'));
    expect(_life(tester, 3), '35');
    await _history(tester);
    final original = find.text('Jogador 3 · Comandante do jogador 2');
    final undo = find.text('Desfeito: Jogador 3 · Comandante do jogador 2');
    expect(undo, findsOneWidget);
    expect(original, findsOneWidget);
    expect(
      tester.getTopLeft(undo).dy,
      lessThan(tester.getTopLeft(original).dy),
    );
    expect(
      find.textContaining('Dano: 0 → 1 (+1) · Vida: 35 → 34'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Dano: 1 → 0 (-1) · Vida: 34 → 35'),
      findsOneWidget,
    );
    final poison = find.text('Jogador 3 · Veneno');
    final life = find.text('Jogador 3 · Vida');
    final scrollable = find.byType(Scrollable).last;
    await tester.scrollUntilVisible(life, 130, scrollable: scrollable);
    expect(poison, findsOneWidget); // Decrement at zero did not add a row.
    expect(find.textContaining('40 → 35 (-5)'), findsOneWidget);
  });

  testWidgets(
    'landscape menu opens history; reset makes an undoable boundary',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(780, 400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await _mount(tester, fullTable: true);
      await _tap(tester, _seatControl('plus', 3));
      final menu = find.byTooltip('Opções da mesa');
      await _tap(tester, menu);
      await _tap(tester, find.text('Configurar mesa'));
      final restart = find.text('Reiniciar mesa');
      await tester.ensureVisible(restart);
      await _tap(tester, restart);
      await _tap(tester, find.text('Cancelar'));
      expect(_life(tester, 3), '41');
      await _tap(tester, menu);
      await _tap(tester, find.text('Configurar mesa'));
      await tester.ensureVisible(restart);
      await _tap(tester, restart);
      await _tap(tester, find.widgetWithText(FilledButton, 'Reiniciar'));
      expect(_life(tester, 3), '40');
      await _tap(tester, menu);
      await _tap(tester, find.text('Desfazer'));
      expect(_life(tester, 3), '41');
      await _tap(tester, menu);
      await _tap(tester, find.text('Histórico da mesa'));
      expect(find.text('Desfeito: Nova partida'), findsOneWidget);
      expect(find.text('Nova partida'), findsOneWidget);
      final oldLife = find.text('Jogador 3 · Vida');
      await tester.scrollUntilVisible(
        oldLife,
        80,
        scrollable: find.byType(Scrollable).last,
      );
      expect(oldLife, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
