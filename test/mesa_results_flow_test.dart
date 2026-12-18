import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _show(WidgetTester tester, {bool horizontal = false}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: MiaugicMesaPage(onOpenRules: () {}, fullTable: horizontal),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _dismiss(WidgetTester tester, Finder content) async {
  Navigator.of(tester.element(content)).pop();
  await tester.pumpAndSettle();
}

Future<void> _rename(WidgetTester tester, int player, String name) async {
  await _tap(tester, find.byKey(ValueKey('player-details-$player')));
  await _tap(tester, find.text('Editar nome'));
  await tester.enterText(find.byType(TextField).hitTestable(), name);
  await _tap(tester, find.text('Salvar nome'));
  await _dismiss(tester, find.text('Editar nome'));
}

Future<void> _reset(WidgetTester tester) async {
  await _tap(tester, find.byTooltip('Configurar mesa'));
  await _tap(tester, find.text('Reiniciar mesa'));
  await _tap(tester, find.widgetWithText(FilledButton, 'Reiniciar'));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'name edits and undo preserve immutable move and result snapshots',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await _show(tester);

      await _rename(tester, 1, 'Lia');
      await _tap(tester, find.byKey(const ValueKey('player-plus-1')));
      await _rename(tester, 1, 'Maju');
      await _tap(tester, find.byTooltip('Desfazer'));
      await _tap(tester, find.byTooltip('Histórico da mesa'));
      expect(find.text('Lia · Vida'), findsOneWidget);
      expect(find.text('Desfeito: Lia · Vida'), findsOneWidget);
      await _dismiss(tester, find.text('Histórico da mesa'));

      await _tap(tester, find.byTooltip('Resultados das partidas'));
      expect(find.text('Nenhum resultado registrado.'), findsOneWidget);
      await _tap(tester, find.text('Finalizar partida'));
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Confirmar resultado'),
            )
            .onPressed,
        isNull,
      );
      await _tap(tester, find.byType(DropdownButtonFormField<int>));
      await _tap(tester, find.text('Jogador 1 · Maju').hitTestable());
      await _tap(tester, find.text('Confirmar resultado'));
      expect(find.text('Maju ganhou'), findsOneWidget);
      expect(find.text('Finalizar partida'), findsNothing);
      expect(
        find.textContaining(RegExp(r'\d\d/\d\d/\d{4} · \d\d:\d\d:\d\d')),
        findsOneWidget,
      );
      await _dismiss(tester, find.text('Resultados das partidas'));

      await _rename(tester, 1, 'Clara');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await _show(tester);
      expect(find.text('Clara'), findsOneWidget);
      await _tap(tester, find.byTooltip('Resultados das partidas'));
      expect(find.text('Maju ganhou'), findsOneWidget);
      expect(find.text('Finalizar partida'), findsNothing);
      await _dismiss(tester, find.text('Resultados das partidas'));

      await _reset(tester);
      await _tap(tester, find.byTooltip('Desfazer'));
      await _tap(tester, find.byTooltip('Resultados das partidas'));
      expect(find.text('Maju ganhou'), findsOneWidget);
      expect(find.text('Finalizar partida'), findsNothing);
      await _dismiss(tester, find.text('Resultados das partidas'));

      await _reset(tester);
      await _tap(tester, find.byTooltip('Resultados das partidas'));
      await _tap(tester, find.text('Finalizar partida'));
      await _tap(tester, find.byType(DropdownButtonFormField<int>));
      await _tap(tester, find.text('Empate').hitTestable());
      await _tap(tester, find.text('Confirmar resultado'));
      expect(find.text('Empate'), findsOneWidget);
      expect(find.text('Maju ganhou'), findsOneWidget);
      expect(find.text('Finalizar partida'), findsNothing);
    },
  );

  testWidgets(
    'landscape center menu can rename and see results without swipe',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 360);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await _show(tester, horizontal: true);
      await _tap(tester, find.byTooltip('Opções da mesa'));
      await _tap(tester, find.text('Nomes dos jogadores'));
      await _tap(tester, find.text('Jogador 2'));
      await tester.enterText(find.byType(TextField), 'Bia');
      await _tap(tester, find.text('Salvar nome'));
      expect(find.text('Bia'), findsOneWidget);
      await _tap(tester, find.byTooltip('Opções da mesa'));
      await _tap(tester, find.text('Resultados das partidas'));
      expect(find.text('Finalizar partida'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
