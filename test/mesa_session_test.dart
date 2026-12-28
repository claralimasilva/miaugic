import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:miaugic/mesa_recent_uses.dart';
import 'package:miaugic/mesa_history.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:miaugic/mesa_results.dart';
import 'package:miaugic/mesa_results_backup.dart';
import 'package:miaugic/mesa_session_record.dart';
import 'package:miaugic/mesa_seat_profiles.dart';
import 'package:miaugic/mesa_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _prefsKey = 'miaugic.mesao.v1';

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test('comeback replaces the previous elimination, including undo', () {
    final eliminated = <int>[];
    updateMesaSessionEliminations(eliminated, [1, 1, 1, 1], [1, 0, 1, 1]);
    updateMesaSessionEliminations(eliminated, [1, 0, 1, 1], [1, 0, 1, 0]);
    updateMesaSessionEliminations(eliminated, [1, 0, 1, 0], [1, 1, 1, 0]);
    updateMesaSessionEliminations(eliminated, [1, 1, 1, 0], [1, 1, 0, 0]);
    updateMesaSessionEliminations(eliminated, [1, 1, 0, 0], [1, 0, 0, 0]);
    expect(eliminated, [3, 2, 1]);
    expect(mesaSessionPlaces(seats: 4, eliminated: eliminated, winnerSeat: 0), [
      1,
      2,
      3,
      4,
    ]);
    expect(mesaSessionPlaces(seats: 4, eliminated: [3], winnerSeat: null), [
      null,
      null,
      null,
      4,
    ]);
  });

  test(
    'session reports survive export, import, and old result coexistence',
    () {
      final start = DateTime.utc(2026, 12, 19);
      final end = start.add(const Duration(minutes: 18));
      final result = MesaMatchResult(
        id: 'mesa-1',
        playedAt: end,
        playerNames: ['Clara', 'Beta'],
        playerDecks: ['Krenko', null],
        winnerSeat: 0,
        session: MesaSessionReport.capture(
          startedAt: start,
          endedAt: end,
          places: [1, 2],
          newestFirst: [
            MesaHistoryEntry(
              kind: MesaHistoryKind.life,
              at: end,
              player: 2,
              before: 3,
              after: 0,
            ),
          ],
          historyTruncated: false,
          endedEarly: false,
        ),
      );
      final local = MesaMatchResults()
        ..record(result)
        ..record(
          MesaMatchResult(
            id: 'mesa-0',
            playedAt: start,
            playerNames: ['A', 'B'],
            winnerSeat: null,
          ),
        );
      final incoming = decodeMesaResultsBackup(
        utf8.encode(encodeMesaResultsBackup(local)),
      );
      final imported = MesaMatchResults();
      expect(mergeMesaResultsBackup(imported, incoming).added, 2);
      expect(imported.newestFirst.first.session?.places, [1, 2]);
      expect(
        imported.newestFirst.first.session?.duration,
        const Duration(minutes: 18),
      );
      expect(imported.newestFirst.first.session?.moves.single.after, 0);
      expect(imported.newestFirst.last.session, isNull);
    },
  );

  testWidgets('setup suggests past names and only selects an existing deck', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    MesaCardArt art(String name) => MesaCardArt.fromJson({
      'name': name,
      'artist': 'Sintético',
      'typeLine': 'Legendary Creature — Cat',
      'oracleId': 'ab000000-0000-0000-0000-000000000001',
      'image': 'https://cards.scryfall.io/art_crop/front/a/b/ab000000-0000-0000-0000-000000000001.jpg',
      'source': 'https://scryfall.com/card/abc/1/carta',
    })!;
    final past = art('Comandante anterior');
    final current = art('Comandante atual');
    var deck = LocalDeck.create('Deck existe').changeCard(current, 1);
    deck = deck.chooseCommander(deck.cards.single.id);
    await DeckLibrary.save([deck], expected: const []);
    final match = MesaMatchResult(
      id: 'saved-match',
      playedAt: DateTime.utc(2026),
      playerNames: ['Ana Maria', 'Pedro'],
      playerDecks: [past.name, null],
      winnerSeat: 0,
    );
    final recent = MesaRecentUse(
      matchId: match.id,
      seat: 0,
      profile: MesaSeatProfile(
        name: 'Ana Maria',
        art: past,
        partnerArt: null,
        hasPartner: false,
      ),
      deck: (id: 'deleted-deck', label: 'Deck anterior'),
    );
    MesaSessionSetup? setup;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                setup = await showDialog<MesaSessionSetup>(
                  context: context,
                  builder: (_) => MesaSessionSetupDialog(
                    seats: 2,
                    names: const [null, 'Pedro'],
                    search: MesaArtSearch(),
                    art: const {},
                    partners: const {},
                    partnerSeats: const {},
                    results: [match],
                    recent: [recent],
                  ),
                );
              },
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await _tap(tester, find.text('Abrir'));
    final name = find.byKey(const ValueKey('mesa-session-name-0'));
    await tester.enterText(name, 'ana');
    await tester.pumpAndSettle();
    await _tap(tester, find.widgetWithText(ActionChip, 'Ana Maria'));
    expect(tester.widget<TextField>(name).controller!.text, 'Ana Maria');
    final drawer = find.widgetWithText(ExpansionTile, 'Decks anteriores (1)');
    expect(drawer, findsOneWidget);
    expect(find.text('Deck anterior · Comandante anterior'), findsNothing);
    await _tap(tester, drawer);
    expect(find.text('Deck anterior · Comandante anterior'), findsOneWidget);
    await _tap(tester, drawer);
    expect(find.text('Deck anterior · Comandante anterior'), findsNothing);
    await _tap(tester, drawer);
    await _tap(tester, find.text('Deck anterior · Comandante anterior'));
    expect(find.text('Comandante anterior'), findsOneWidget);

    await _tap(tester, find.byTooltip('Escolher este deck salvo'));
    expect(find.text('Nenhum deck salvo com comandante.'), findsOneWidget);
    expect(find.text('Deck existe · Comandante atual'), findsNothing);
    Navigator.of(tester.element(find.byType(SimpleDialog))).pop();
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Escolher deck salvo').first);
    await _tap(tester, find.text('Deck existe · Comandante atual'));
    expect(find.text('Comandante atual'), findsOneWidget);
    await _tap(tester, find.text('Começar agora'));
    expect(setup?.names.first, 'Ana Maria');
    expect(setup?.art[0]?.name, current.name);
    expect(setup?.decks[0], (id: deck.id, label: deck.name));
    expect(tester.takeException(), isNull);
  });

  testWidgets('iniciar, encerrar e abrir relatório pelo troféu', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 880);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      _prefsKey: jsonEncode({
        'table': {
          'startingLife': 1,
          'players': [
            for (var i = 0; i < 4; i++)
              {'life': 1, 'poison': 0, 'damage': <String, int>{}},
          ],
        },
      }),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MiaugicMesaPage(onOpenRules: () {})),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Iniciar partida'));
    await tester.enterText(
      find.byKey(const ValueKey('mesa-session-name-0')),
      'Clara',
    );
    await _tap(tester, find.text('Começar agora'));
    expect(find.bySemanticsLabel('Tempo de partida'), findsOneWidget);
    for (final seat in [4, 3, 2]) {
      await _tap(tester, find.byKey(ValueKey('player-minus-$seat')));
    }
    await _tap(tester, find.text('Encerrar partida'));
    await _tap(tester, find.text('Salvar resultado'));
    expect(find.bySemanticsLabel('Tempo de partida'), findsNothing);
    await _tap(tester, find.byTooltip('Resultados das partidas'));
    await _tap(tester, find.text('Clara ganhou'));
    expect(find.text('Relatório da partida'), findsOneWidget);
    expect(find.text('1º · Clara'), findsOneWidget);
    expect(find.text('2º · Jogador 2'), findsOneWidget);
    expect(find.text('3º · Jogador 3'), findsOneWidget);
    expect(find.text('4º · Jogador 4'), findsOneWidget);
  });
}
