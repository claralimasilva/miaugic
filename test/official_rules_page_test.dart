import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/official_rules_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const sample = '''
100.1. Main item.
100.1a Continuation of the item.
Example of a continuation.
702.19. Trample in a fixture.
702.19a A card has trample.
702.190. A separate record.
903.1. Commander fixture.
''';

  test(
    'indexes numbered paragraphs and number searches respect ID boundaries',
    () {
      final rules = indexOfficialRules(sample);
      expect(rules.length, 6);
      expect(rules[1].text, contains('Example of a continuation.'));
      expect(
        searchOfficialRules(rules, 'regra 702.19.').map((rule) => rule.id),
        ['702.19', '702.19a'],
      );
      expect(searchOfficialRules(rules, 'atropelar').map((rule) => rule.id), [
        '702.19',
        '702.19a',
      ]);
    },
  );

  testWidgets('follows references inline, then closes one or all', (
    tester,
  ) async {
    final rules = indexOfficialRules('''
701.34b The original. See rule 810.
810. Linked section. See rule 810.1.
810.1. Another text. See rule 701.34b.
''');
    final byId = {for (final rule in rules) rule.id: rule};
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: OfficialRuleTrail(
              original: byId['701.34b']!,
              index: byId,
              translate: (_) async => 'Texto traduzido.',
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ver regra 810'));
    await tester.pumpAndSettle();
    expect(find.text('Regra 810'), findsOneWidget);
    await tester.tap(find.text('Ver regra 810.1'));
    await tester.pumpAndSettle();
    expect(find.text('Regra 701.34b já aberta'), findsOneWidget);
    await tester.tap(find.text('Fechar este trecho'));
    await tester.pumpAndSettle();
    expect(find.text('Regra 810'), findsOneWidget);
    expect(find.text('Regra 810.1'), findsNothing);
    await tester.tap(find.text('Fechar todas as referências'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Traduzir com Google'));
    await tester.pumpAndSettle();
    expect(find.text('Texto traduzido.'), findsOneWidget);
    expect(find.text('Traduzido pelo Google · não oficial'), findsOneWidget);
    await tester.tap(find.text('Ver original'));
    await tester.pumpAndSettle();
    expect(find.text('The original. See rule 810.'), findsOneWidget);
  });

  test('checks exact published text when provided locally', () {
    final path = Platform.environment['MIAUGIC_TEST_OFFICIAL_TXT'];
    if (path == null) return;
    final rules = indexOfficialRules(File(path).readAsStringSync());
    expect(rules.length, greaterThan(3000));
    expect(searchOfficialRules(rules, '903.10a'), isNotEmpty);
    expect(searchOfficialRules(rules, '702.19'), isNotEmpty);
  });

  testWidgets('downloads only by request, then reloads the offline index', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    var downloads = 0;
    final whole =
        '$sample\n${List.generate(1000, (i) => '110.${i + 1}. Test rule.').join('\n')}';
    Widget app() => MaterialApp(
      home: MiaugicOfficialRulesPage(
        openSource: () {},
        download: () async {
          downloads++;
          return whole;
        },
      ),
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(downloads, 0);
    await tester.tap(find.byKey(const ValueKey('download-complete-rules')));
    await tester.pumpAndSettle();
    expect(downloads, 1);
    await tester.enterText(
      find.byKey(const ValueKey('search-complete-rules')),
      '702.19',
    );
    await tester.pumpAndSettle();
    expect(find.text('Regra 702.19'), findsOneWidget);
    expect(find.text('Regra 702.190'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-complete-rules')), findsOneWidget);
    expect(downloads, 1);
  });
}
