import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_groups.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _prefsKey = 'miaugic.mesao.v1';

String _mesaFixture(
  List<String> names, {
  bool active = false,
  bool partner = false,
  int life = 40,
}) => jsonEncode({
  'table': {
    'startingLife': 40,
    'players': [
      for (final _ in names)
        {'life': life, 'poison': 0, 'damage': <String, int>{}},
    ],
  },
  'playerNames': names,
  if (partner) 'partnerSeats': [1],
  if (active) 'sessionStartedAt': DateTime.utc(2026, 12, 20).toIso8601String(),
  if (active) 'sessionManaged': true,
});

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Widget _app() => MaterialApp(
  home: Scaffold(body: MiaugicMesaPage(onOpenRules: () {})),
);

void main() {
  testWidgets('save a roster, restart, then use it with neutral counters', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      _prefsKey: _mesaFixture(['Ana', 'Ana'], life: 27, partner: true),
    });
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('Opções da mesa'));
    await _tap(tester, find.text('Mesões salvos'));
    await _tap(tester, find.text('Salvar mesa atual'));
    await tester.enterText(find.byType(TextFormField), 'Sexta');
    await _tap(tester, find.widgetWithText(FilledButton, 'Salvar mesão'));
    expect(find.text('Sexta'), findsOneWidget);
    expect(find.text('Ana · Ana'), findsOneWidget);
    await _tap(tester, find.text('Fechar'));

    final prefs = await SharedPreferences.getInstance();
    final group = MesaGroupsStore(prefs).read().single;
    expect(group.seats.length, 2);
    expect(group.seats.first.hasPartner, isFalse);
    expect(group.seats.last.hasPartner, isTrue);
    expect(group.toJson().keys, unorderedEquals(['id', 'name', 'seats']));
    expect(group.seats.first.toJson(), {'name': 'Ana'});

    await tester.pumpWidget(const SizedBox.shrink());
    await prefs.setString(
      _prefsKey,
      _mesaFixture(['Bia', 'Nina', 'Rui'], life: 19),
    );
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-life-3')), findsOneWidget);
    await _tap(tester, find.byTooltip('Opções da mesa'));
    await _tap(tester, find.text('Mesões salvos'));
    await _tap(tester, find.widgetWithText(TextButton, 'Usar'));
    await _tap(tester, find.text('Trocar mesão'));

    final saved = jsonDecode(prefs.getString(_prefsKey)!) as Map;
    expect((saved['playerNames'] as List).take(2), ['Ana', 'Ana']);
    expect(saved['partnerSeats'], [1]);
    expect((saved['table'] as Map)['players'], [
      {'life': 40, 'poison': 0, 'damage': <String, int>{}},
      {'life': 40, 'poison': 0, 'damage': <String, int>{}},
    ]);
    expect(saved['history'], isEmpty);
    expect(saved.containsKey('sessionStartedAt'), isFalse);
    expect(find.byKey(const ValueKey('player-life-3')), findsNothing);
  });

  testWidgets('active match blocks using groups but permits isolated edits', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final original = _mesaFixture(['Clara', 'Bia'], active: true, life: 19);
    SharedPreferences.setMockInitialValues({
      _prefsKey: original,
      mesaGroupsStorageKey: '[{"id":"1","name":"Grupo","seats":[{"name":"Bia"},{"name":"Clara"}]},{"id":"2","name":"Grupo","seats":[{"name":"Clara"},{"name":"Bia"}]}]',
    });
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await _tap(tester, find.byTooltip('Opções da mesa'));
    await _tap(tester, find.text('Mesões salvos'));
    expect(
      find.text('Encerre a partida atual para trocar de mesão.'),
      findsOneWidget,
    );
    expect(
      tester
          .widgetList<TextButton>(find.widgetWithText(TextButton, 'Usar'))
          .every((button) => button.onPressed == null),
      isTrue,
    );
    Finder inGroup(String id, String tooltip) => find.descendant(
      of: find.byKey(ValueKey('mesa-group-$id')),
      matching: find.byTooltip(tooltip),
    );
    await _tap(tester, inGroup('2', 'Renomear este mesão'));
    await tester.enterText(find.byType(TextFormField), 'Domingo');
    await _tap(tester, find.widgetWithText(FilledButton, 'Salvar mesão'));
    final prefs = await SharedPreferences.getInstance();
    final store = MesaGroupsStore(prefs);
    expect(store.read().map((item) => item.name), ['Grupo', 'Domingo']);
    await _tap(tester, inGroup('1', 'Apagar este mesão'));
    await _tap(tester, find.text('Cancelar'));
    expect(store.read().length, 2);
    await _tap(tester, inGroup('1', 'Apagar este mesão'));
    await _tap(tester, find.text('Apagar mesão'));
    expect(store.read().single.id, '2');
    expect(store.read().single.seats.map((seat) => seat.name), [
      'Clara',
      'Bia',
    ]);
    expect(prefs.getString(_prefsKey), original);
  });
}
