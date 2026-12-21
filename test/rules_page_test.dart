import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    SharedPreferences.setMockInitialValues({});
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
    expect(find.text('1 resultado'), findsOneWidget);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Commander'));
    await tester.pumpAndSettle();
    expect(find.text('Nenhuma regra encontrada'), findsOneWidget);
    await tester.tap(find.text('Buscar em todos os temas'));
    await tester.pumpAndSettle();
    expect(find.text('Atropelar'), findsOneWidget);
    await tester.tap(find.byTooltip('Limpar busca'));
    await tester.pumpAndSettle();
    expect(find.text('${miaugicRules.length} resultados'), findsOneWidget);

    await tester.tap(find.text('Arquivo de regras'));
    await tester.pumpAndSettle();
    final source = find.text('Abrir fonte na Wizards');
    await tester.ensureVisible(source);
    await tester.tap(source);
    expect(opened, 1);
  });

  testWidgets('one count covers official-only and mixed local results', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'miaugic.official-rules-text.v1': [
        '100.1. Main item.',
        for (var number = 2; number <= 1000; number++)
          '100.$number Fixture rule.',
        '702.19. Trample in combat.',
        '701.27a. To proliferate, choose permanents.',
        '701.27b. A player may proliferate.',
        '701.27c. Example of proliferate.',
        '903.1. Commander fixture.',
      ].join('\n'),
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 1200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicRulesPage(
            onOpenOfficialRules: () {},
            downloadOfficialRules: () async {
              requests++;
              throw StateError('Unexpected search download');
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('miaugic-rules-search'));
    for (final query in ['prolife', 'proliferar']) {
      await tester.enterText(search, query);
      await tester.pumpAndSettle();
      expect(find.text('3 resultados'), findsOneWidget);
      expect(find.text('Regra oficial'), findsNWidgets(3));
      expect(find.text('Nenhuma regra encontrada'), findsNothing);
      expect(find.text('0 resumos'), findsNothing);
    }
    await tester.enterText(search, 'atropelar');
    await tester.pumpAndSettle();
    expect(find.text('2 resultados'), findsOneWidget);
    expect(find.text('Resumo'), findsOneWidget);
    expect(find.text('Regra oficial'), findsOneWidget);
    expect(find.text('Atropelar'), findsOneWidget);
    expect(find.text('Trample in combat.'), findsOneWidget);
    await tester.enterText(search, 'xyz inconcebível');
    await tester.pumpAndSettle();
    expect(find.text('0 resultados'), findsOneWidget);
    expect(find.text('Nenhuma regra encontrada'), findsOneWidget);
    expect(requests, 0);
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
