import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:miaugic/mesa_recent_uses.dart';
import 'package:miaugic/mesa_history.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:miaugic/mesa_opening.dart';
import 'package:miaugic/mesa_results.dart';
import 'package:miaugic/mesa_results_backup.dart';
import 'package:miaugic/mesa_session_record.dart';
import 'package:miaugic/mesa_seat_profiles.dart';
import 'package:miaugic/mesa_session.dart';
import 'package:miaugic/miaugic_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _prefsKey = 'miaugic.mesao.v1';

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

class _SequenceRandom implements math.Random {
  _SequenceRandom(this.values);
  final List<int> values;
  int index = 0;
  @override
  int nextInt(int max) => values[index++] - 1;
  @override
  bool nextBool() => throw UnimplementedError();
  @override
  double nextDouble() => throw UnimplementedError();
}

void main() {
  test('opening D20 re-rolls only tied highest logical seats', () {
    final random = _SequenceRandom([20, 15, 20, 19, 1, 6]);
    final draw = MesaOpeningDraw(4, random);
    expect(draw.rounds, [
      {0: 20, 1: 15, 2: 20, 3: 19},
      {0: 1, 2: 6},
    ]);
    expect(draw.winner, 2);
    expect(random.index, 6);
  });

  test('starter survives result corrections and backup round trip', () {
    final result = MesaMatchResult(
      id: 'mesa-1',
      playedAt: DateTime.utc(2026),
      playerNames: ['Clara', 'Pedro'],
      winnerSeat: 0,
      startingSeat: 1,
    );
    final corrected = result.correctDecks({0: (commander: 'Gisa', deck: null)});
    final exported = MesaMatchResults()..record(corrected);
    final restored = decodeMesaResultsBackup(
      utf8.encode(encodeMesaResultsBackup(exported)),
    );
    final imported = MesaMatchResults();
    mergeMesaResultsBackup(imported, restored);
    expect(imported.newestFirst.single.startingName, 'Pedro');
    expect(imported.newestFirst.single.winnerName, 'Clara');
    final legacy = result.toJson()..remove('startingSeat');
    expect(MesaMatchResult.tryFromJson(legacy)!.startingSeat, isNull);
  });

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
    final drawer = find.text('Decks anteriores (1)');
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
        home: Scaffold(
          body: MiaugicMesaPage(
            onOpenRules: () {},
            openingRandom: _SequenceRandom([1, 20, 20, 7, 12, 3]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Iniciar partida'));
    await tester.enterText(
      find.byKey(const ValueKey('mesa-session-name-0')),
      'Clara',
    );
    await _tap(tester, find.text('Começar agora'));
    expect(find.bySemanticsLabel('Tempo de partida'), findsNothing);
    expect(find.byKey(const ValueKey('mesa-opening-board')), findsOneWidget);
    expect(find.byKey(const ValueKey('mesa-opening-seat-4')), findsOneWidget);
    // Tie reroll: two contenders only, and all scoring is still blocked.
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('COMEÇA!'), findsOneWidget);
    expect(find.text('Fora do desempate'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('player-minus-1')), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    final waiting = jsonDecode(prefs.getString(_prefsKey)!) as Map;
    expect(waiting['startingSeat'], 1);
    expect(waiting['sessionStartedAt'], isNull);
    await _tap(tester, find.byKey(const ValueKey('mesa-opening-seat-2')));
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
    expect(find.text('Começou: Jogador 2'), findsOneWidget);
    expect(find.text('1º · Clara'), findsOneWidget);
    expect(find.text('2º · Jogador 2'), findsOneWidget);
    expect(find.text('3º · Jogador 3'), findsOneWidget);
    expect(find.text('4º · Jogador 4'), findsOneWidget);
  });
  testWidgets('opening result survives restart; timer starts only on touch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(880, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      _prefsKey: jsonEncode({
        'table': {
          'startingLife': 40,
          'players': [
            for (var i = 0; i < 6; i++)
              {'life': 40, 'poison': 0, 'damage': <String, int>{}},
          ],
        },
        'sessionManaged': true,
        'openingPending': true,
        'startingSeat': 4,
        'openingScores': {'0': 3, '4': 19},
      }),
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicMesaPage(fullTable: true, onOpenRules: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('COMEÇA!'), findsOneWidget);
    expect(find.byKey(const ValueKey('mesa-opening-seat-6')), findsOneWidget);
    expect(find.byKey(const ValueKey('player-plus-5')), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    final before = jsonDecode(prefs.getString(_prefsKey)!) as Map;
    expect(before['sessionStartedAt'], isNull);
    // Tap a different seat: the chosen first player does not change.
    await _tap(tester, find.byKey(const ValueKey('mesa-opening-seat-1')));
    expect(find.byKey(const ValueKey('mesa-opening-board')), findsNothing);
    final after = jsonDecode(prefs.getString(_prefsKey)!) as Map;
    expect(after['sessionStartedAt'], isA<String>());
    expect(after['startingSeat'], 4);
    expect(after['openingPending'], isNull);
    expect(tester.takeException(), isNull);
  });

  test('MesaOpeningDraw rejects fewer than 2 seats', () {
    expect(() => MesaOpeningDraw(1, math.Random(0)), throwsArgumentError);
    expect(() => MesaOpeningDraw(0, math.Random(0)), throwsArgumentError);
  });

  testWidgets(
    '6-player opening board handles 320 dp, landscape, 1.5x text, and light/dark themes',
    (tester) async {
      for (final size in const [Size(320, 640), Size(800, 360)]) {
        for (final brightness in Brightness.values) {
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = size;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          SharedPreferences.setMockInitialValues({
            _prefsKey: jsonEncode({
              'version': 1,
              'table': {
                'match': 1,
                'startingLife': 40,
                'players': [
                  for (var i = 0; i < 6; i++)
                    {'life': 40, 'poison': 0, 'damage': <String, int>{}},
                ],
              },
              'sessionManaged': true,
              'openingPending': true,
              'startingSeat': 4,
              'openingScores': {'0': 3, '4': 19},
            }),
          });
          await tester.pumpWidget(
            MaterialApp(
              theme: miaugicTheme(brightness),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: const TextScaler.linear(1.5),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: MiaugicMesaPage(fullTable: true, onOpenRules: () {}),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('COMEÇA!'), findsOneWidget);
          expect(find.text('Fora do desempate'), findsNWidgets(4));
          final winningSemantics = tester.widget<Semantics>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('mesa-opening-seat-5')),
                  matching: find.byType(Semantics),
                )
                .first,
          );
          expect(winningSemantics.properties.button, isTrue);
          expect(winningSemantics.properties.onTap, isNotNull);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        }
      }
    },
  );
}
