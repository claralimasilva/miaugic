import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/main.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:miaugic/mesa_results.dart';
import 'package:miaugic/mesa_recent_uses.dart';
import 'package:miaugic/mesa_seat_profiles.dart';
import 'package:miaugic/mesa_session_record.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Exercise the actual preferences readback even when its cache reports a write.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _prefsKey = 'miaugic.mesao.v1';

Future<void> _show(WidgetTester tester, {bool fullTable = false}) async {
  await tester.pumpWidget(
    fullTable
        ? MaterialApp(
            home: Scaffold(
              body: MiaugicMesaPage(onOpenRules: () {}, fullTable: true),
            ),
          )
        : const MiaugicApp(),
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
  await tester.enterText(find.byKey(const ValueKey('mesa-player-name')), name);
  await _tap(tester, find.text('Salvar nome'));
  await _dismiss(tester, find.text('Editar nome'));
}

Future<void> _reset(WidgetTester tester) async {
  await _tap(tester, find.byTooltip('Opções da mesa'));
  await _tap(tester, find.text('Configurar mesa'));
  await _tap(tester, find.text('Reiniciar mesa'));
  await _tap(tester, find.widgetWithText(FilledButton, 'Reiniciar'));
}

Map<String, String> _card(String name) => {
  'name': name,
  'artist': 'Arte de teste',
  'image': 'https://cards.scryfall.io/art_crop/front/c/b/cb30f933-1e1b-4b98-933e-81518c21c60d.jpg',
  'source': 'https://scryfall.com/card/fixture/1',
};

class _ResultWriteStore extends InMemorySharedPreferencesStore {
  _ResultWriteStore(String before)
    : super.withData({'flutter.$_prefsKey': before});

  final firstWrite = Completer<void>();
  final attempts = <String>[];

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.$_prefsKey' &&
        value is String &&
        (jsonDecode(value) as Map)['matchFinished'] == true) {
      attempts.add(value);
      if (attempts.length == 1) {
        await firstWrite.future;
        return false;
      }
      // A negative acknowledgment can also follow a committed write.
      await super.setValue(valueType, key, value);
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  for (final mode in [Brightness.light, Brightness.dark]) {
    testWidgets('controls and artist credit remain usable in ${mode.name}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 740);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({
        _prefsKey: jsonEncode({
          'table': {
            'startingLife': 40,
            'players': List.generate(
              2,
              (_) => {'life': 40, 'poison': 0, 'damage': <String, int>{}},
            ),
          },
          'seatArt': {'0': _card('Comandante')},
          'playerNames': ['Ana', 'Pedro'],
          'undo': [],
        }),
      });
      Future<void> show({required bool landscape}) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: mode),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.5)),
              child: child!,
            ),
            home: Scaffold(
              body: MiaugicMesaPage(onOpenRules: () {}, fullTable: landscape),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(landscape: false);
      expect(find.byTooltip('Rolar dados').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Desfazer').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Configurar mesa'), findsNothing);
      await _tap(tester, find.byTooltip('Opções da mesa'));
      expect(find.text('Configurar mesa'), findsOneWidget);
      expect(find.text('Mesões salvos'), findsOneWidget);
      await _dismiss(tester, find.text('Configurar mesa'));

      tester.view.physicalSize = const Size(740, 320);
      await show(landscape: true);
      final credit = find.textContaining('Arte: Arte de teste');
      expect(credit, findsOneWidget);
      final ink = tester.widget<Text>(credit).style!.color!;
      final background =
          tester
                  .widget<DecoratedBox>(
                    find
                        .ancestor(
                          of: credit,
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration;
      final luminances = [
        ink.computeLuminance(),
        background.color!.computeLuminance(),
      ]..sort();
      expect(
        (luminances.last + .05) / (luminances.first + .05),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        tester.getRect(credit).overlaps(tester.getRect(find.text('Ana'))),
        isFalse,
      );
      await _tap(tester, find.byTooltip('Opções da mesa'));
      expect(find.text('Rolar dados'), findsOneWidget);
      expect(find.text('Desfazer'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('result stays pending and retries the same session once', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final started = DateTime.now().toUtc().subtract(
      const Duration(minutes: 10),
    );
    final before = jsonEncode({
      'table': {
        'startingLife': 40,
        'match': 1,
        'players': [
          {'life': 25, 'poison': 0, 'damage': <String, int>{}},
          {'life': 12, 'poison': 0, 'damage': <String, int>{}},
        ],
      },
      'matchSequence': 1,
      'matchFinished': false,
      'sessionManaged': true,
      'sessionStartedAt': started.toIso8601String(),
      'eliminatedSeats': [],
      'playerNames': ['Ana', 'Pedro'],
      'undo': [],
      'results': [],
    });
    final previousStore = SharedPreferencesStorePlatform.instance;
    SharedPreferences.setMockInitialValues({});
    final store = _ResultWriteStore(before);
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() {
      SharedPreferences.setMockInitialValues({});
      SharedPreferencesStorePlatform.instance = previousStore;
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(body: MiaugicMesaPage(onOpenRules: () {})),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Encerrar partida'));
    final save = find.widgetWithText(FilledButton, 'Salvar resultado');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Salvando resultado…'), findsOneWidget);
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    expect(find.text('Resultado salvo neste dispositivo.'), findsNothing);
    expect(store.attempts, hasLength(1));
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Salvando resultado…'), findsOneWidget);

    store.firstWrite.complete();
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Não foi possível confirmar a gravação'),
      findsOneWidget,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    expect(prefs.getString(_prefsKey), before);
    expect(find.text('Resultado salvo neste dispositivo.'), findsNothing);

    await _tap(tester, find.text('Tentar salvar novamente'));
    expect(find.text('Resultado salvo neste dispositivo.'), findsOneWidget);
    expect(store.attempts, [store.attempts.first, store.attempts.first]);
    await prefs.reload();
    final saved = jsonDecode(prefs.getString(_prefsKey)!) as Map;
    expect(saved['matchFinished'], true);
    expect(saved['sessionStartedAt'], isNull);
    expect(saved['table'], (jsonDecode(before) as Map)['table']);
    final rows = saved['results'] as List;
    final result = MesaMatchResult.tryFromJson(rows.single)!;
    expect(result.session!.startedAt, started);
    expect(result.id, 'mesa-1');
    expect(result.playerNames, ['Ana', 'Pedro']);
  });

  testWidgets(
    'edit winner deck in a saved match without changing outcome or other players',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final wrong = MesaCardArt.fromJson(_card('Comandante errado'))!;
      final other = MesaCardArt.fromJson(_card('Outro comandante'))!;
      final right = MesaCardArt.fromJson(_card('Comandante correto'))!;
      var deck = LocalDeck.create('Deck correto').changeCard(right, 1);
      deck = deck.chooseCommander(deck.cards.single.id);
      final at = DateTime.utc(2026, 12, 27, 20);
      final match = MesaMatchResult(
        id: 'mesa-12',
        playedAt: at,
        playerNames: const ['Ana', 'Pedro'],
        playerDecks: [wrong.name, other.name],
        winnerSeat: 0,
        session: MesaSessionReport.capture(
          startedAt: at.subtract(const Duration(minutes: 30)),
          endedAt: at,
          places: const [1, 2],
          newestFirst: const [],
          historyTruncated: false,
          endedEarly: false,
        ),
      );
      final prior = [
        MesaRecentUse(
          matchId: match.id,
          seat: 0,
          profile: MesaSeatProfile(
            name: 'Ana',
            art: wrong,
            partnerArt: null,
            hasPartner: false,
          ),
          deck: (id: 'deck-errado', label: 'Deck errado'),
        ),
        MesaRecentUse(
          matchId: match.id,
          seat: 1,
          profile: MesaSeatProfile(
            name: 'Pedro',
            art: other,
            partnerArt: null,
            hasPartner: false,
          ),
        ),
      ];
      SharedPreferences.setMockInitialValues({
        _prefsKey: jsonEncode({
          'table': {
            'startingLife': 40,
            'players': [
              for (final life in [40, 40, 40, 40])
                {'life': life, 'poison': 0, 'damage': <String, int>{}},
            ],
          },
          'results': [match.toJson()],
          'recentUses': prior.map((use) => use.toJson()).toList(),
        }),
      });
      await DeckLibrary.save([deck], expected: const []);
      await _show(tester);
      final trophy = find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip('Resultados das partidas'),
      );
      await _tap(tester, trophy);
      final tile = find.widgetWithText(ListTile, 'Ana ganhou');
      await _tap(
        tester,
        find.descendant(of: tile, matching: find.byTooltip('Editar resultado')),
      );
      await _tap(
        tester,
        find.byKey(const ValueKey('mesa-edit-result-select-0')),
      );
      await _tap(tester, find.text('Deck correto · Comandante correto'));
      await _tap(tester, find.text('Salvar correção'));
      expect(find.text('Ana ganhou'), findsOneWidget);
      expect(find.textContaining('Deck: Deck correto'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final persisted = jsonDecode(prefs.getString(_prefsKey)!);
      final saved = MesaMatchResult.tryFromJson(
        (persisted['results'] as List).single,
      )!;
      expect(saved.id, match.id);
      expect(saved.winnerSeat, match.winnerSeat);
      expect(saved.playedAt, match.playedAt);
      expect(saved.playerNames, match.playerNames);
      expect(saved.session?.toJson(), match.session?.toJson());
      expect(saved.playerDecks, [right.name, other.name]);
      expect(saved.playerDeckChoices.first, (id: deck.id, label: deck.name));
      final recents = (persisted['recentUses'] as List)
          .map(MesaRecentUse.fromJson)
          .nonNulls
          .toList();
      expect(
        recents.singleWhere((use) => use.seat == 1).toJson(),
        prior[1].toJson(),
      );
      final ana = mesaRecentUses(
        'Ana',
        const ['Ana', 'Pedro'],
        [saved],
        recents,
      ).single;
      expect(ana.label, 'Deck correto · Comandante correto');
      expect(ana.use?.profile.art?.name, right.name);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await _show(tester);
      await _tap(tester, trophy);
      expect(find.text('Ana ganhou'), findsOneWidget);
      expect(find.textContaining('Deck: Deck correto'), findsOneWidget);
      await _tap(tester, find.text('Ana ganhou'));
      expect(find.text('Deck correto · Comandante correto'), findsOneWidget);
      expect(find.text('Outro comandante'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'portrait trophy from Regras confirms the survivor and preserves its commander snapshot',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({
        _prefsKey: jsonEncode({
          'table': {
            'startingLife': 1,
            'players': [
              for (final life in [1, 0, 0, -1])
                {'life': life, 'poison': 0, 'damage': <String, int>{}},
            ],
          },
          'seatArt': {'0': _card('Comandante A')},
          'partnerArt': {'0': _card('Comandante B')},
          'partnerSeats': [0],
        }),
      });
      await _show(tester);
      await _rename(tester, 1, 'Lia');
      await _tap(tester, find.byKey(const ValueKey('player-plus-1')));
      await _rename(tester, 1, 'Maju');
      await _tap(tester, find.byTooltip('Desfazer'));
      await _tap(tester, find.byTooltip('Opções da mesa'));
      await _tap(tester, find.text('Histórico da mesa'));
      expect(find.text('Lia · Vida'), findsOneWidget);
      expect(find.text('Desfeito: Lia · Vida'), findsOneWidget);
      await _dismiss(tester, find.text('Histórico da mesa'));

      await _tap(
        tester,
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Regras'),
        ),
      );
      final trophy = find.descendant(
        of: find.byType(AppBar),
        matching: find.byTooltip('Resultados das partidas'),
      );
      await _tap(tester, trophy);
      final results = find.text('Resultados das partidas');
      expect(
        find.text('Maju é o único jogador não eliminado.'),
        findsOneWidget,
      );
      expect(
        find.text('Comandante: Comandante A + Comandante B'),
        findsOneWidget,
      );
      await _tap(tester, find.text('Registrar vitória'));
      expect(find.text('Confirmar resultado?'), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<int>), findsNothing);
      await _tap(tester, find.text('Cancelar'));
      expect(find.text('Nenhum resultado registrado.'), findsOneWidget);
      await _tap(tester, find.text('Registrar vitória'));
      await _tap(tester, find.text('Salvar resultado'));
      expect(find.text('Maju ganhou'), findsOneWidget);
      expect(find.text('Registrar vitória'), findsNothing);
      expect(
        find.textContaining(RegExp(r'\d\d/\d\d/\d{4} · \d\d:\d\d:\d\d')),
        findsOneWidget,
      );
      await _dismiss(tester, results);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        2,
      );
      await _tap(
        tester,
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Mesão'),
        ),
      );
      await _rename(tester, 1, 'Clara');
      await _reset(tester);

      await _tap(tester, find.byTooltip('Opções da mesa'));

      await _tap(tester, find.text('Histórico da mesa'));
      expect(find.text('Ainda não há alterações registradas.'), findsOneWidget);
      await _dismiss(tester, find.text('Histórico da mesa'));
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.undo_rounded),
            )
            .onPressed,
        isNull,
      );

      await _tap(tester, trophy);
      expect(find.text('Maju ganhou'), findsOneWidget);
      expect(
        find.textContaining('Comandante A + Comandante B'),
        findsOneWidget,
      );
      expect(find.text('Registrar vitória'), findsNothing);
      await _dismiss(tester, results);
      for (var i = 1; i <= 4; i++) {
        await _tap(tester, find.byKey(ValueKey('player-minus-$i')));
      }
      await _tap(tester, trophy);
      expect(find.text('Todos foram eliminados.'), findsOneWidget);
      await _tap(tester, find.text('Registrar empate'));
      await _tap(tester, find.text('Salvar resultado'));
      expect(find.text('Empate'), findsOneWidget);
      expect(find.text('Maju ganhou'), findsOneWidget);

      final drawTile = find.widgetWithText(ListTile, 'Empate');
      final deleteDraw = find.descendant(
        of: drawTile,
        matching: find.byTooltip('Apagar resultado'),
      );
      await _tap(tester, deleteDraw);
      await _tap(tester, find.text('Cancelar'));
      expect(find.text('Empate'), findsOneWidget);
      await _tap(tester, deleteDraw);
      await _tap(tester, find.text('Apagar registro'));
      expect(find.text('Empate'), findsNothing);
      expect(find.text('Maju ganhou'), findsOneWidget);
      expect(find.text('Registrar empate'), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await _show(tester);
      await _tap(tester, trophy);
      expect(find.text('Maju ganhou'), findsOneWidget);
      expect(find.text('Empate'), findsNothing);
      expect(find.text('Registrar empate'), findsNothing);
    },
  );

  testWidgets(
    'landscape center menu still opens names and the result archive',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 360);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({});
      await _show(tester, fullTable: true);
      await _tap(tester, find.byTooltip('Opções da mesa'));
      await _tap(tester, find.text('Nomes dos jogadores'));
      await _tap(tester, find.text('Jogador 2'));
      await tester.enterText(
        find.byKey(const ValueKey('mesa-player-name')),
        'Bia',
      );
      await _tap(tester, find.text('Salvar nome'));
      expect(find.text('Bia'), findsOneWidget);
      await _tap(tester, find.byTooltip('Opções da mesa'));
      await _tap(tester, find.text('Resultados das partidas'));
      expect(find.text('Nenhum resultado registrado.'), findsOneWidget);
      expect(find.textContaining('quando só um jogador'), findsOneWidget);
      expect(find.text('Registrar vitória'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
