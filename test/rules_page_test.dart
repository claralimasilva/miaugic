import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:miaugic/rules_index.dart';
import 'package:miaugic/rules_page.dart';

void main() {
  test('searches Portuguese without accents, English, and rule numbers', () {
    for (final query in ['atropelar', 'TRAMPLE', '702.19', '702.19b']) {
      expect(searchMiaugicRules(query).first.id, '702.19');
    }
    expect(searchMiaugicRules('impeto').first.id, '702.10');
    expect(searchMiaugicRules('903 Commander').first.id, '903');
    expect(searchMiaugicRules('999.99'), isEmpty);
  });

  testWidgets('filters, clears and opens official source', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicRulesPage(onOpenOfficialRules: () => opened++),
        ),
      ),
    );
    final search = find.byKey(const ValueKey('miaugic-rules-search'));
    await tester.enterText(search, 'trample');
    await tester.pumpAndSettle();
    expect(find.text('Atropelar'), findsOneWidget);
    expect(find.text('1 resumo'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Commander'));
    await tester.pumpAndSettle();
    expect(find.text('Nenhuma regra encontrada'), findsOneWidget);
    await tester.tap(find.text('Buscar em todos os temas'));
    await tester.pumpAndSettle();
    expect(find.text('Atropelar'), findsOneWidget);
    await tester.tap(find.byTooltip('Limpar busca'));
    await tester.pumpAndSettle();
    expect(find.text('${miaugicRules.length} resumos'), findsOneWidget);

    await tester.tap(find.text('Abrir regras oficiais'));
    expect(opened, 1);
  });

  testWidgets('narrow layout and large text remain scrollable', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 550);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.65)),
              child: MiaugicRulesPage(onOpenOfficialRules: () {}),
            ),
          ),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('miaugic-rules-search')),
      '903 Commander',
    );
    await tester.pumpAndSettle();
    final rule = find.text('Regra 903 · Commander');
    await tester.scrollUntilVisible(
      rule,
      180,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(rule, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
