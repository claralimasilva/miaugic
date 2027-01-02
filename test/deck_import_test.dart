import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/deck_import.dart';
import 'package:miaugic/deck_analysis.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/decks_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'deck_library_test.dart' show FakeDeckStorage, sample;

Map<String, Object> fakeCard(
  String name,
  int number, {
  String set = 'syn',
  int? oracle,
}) {
  String uuid(int n) =>
      'ab000000-0000-0000-0000-${n.toRadixString(16).padLeft(12, '0')}';
  final id = uuid(number + (set == 'alt' ? 1000 : 0));
  return {
    'object': 'card',
    'name': name,
    'id': id,
    'oracle_id': uuid(oracle ?? number),
    'set': set,
    'collector_number': '$number',
    'set_name': 'Edição $set',
    'artist': 'Artista sintético',
    'type_line': 'Creature — Cat',
    'oracle_text': 'Draw a card.',
    'scryfall_uri': 'https://scryfall.com/card/$set/$number/card',
    'image_uris': {
      'art_crop': 'https://cards.scryfall.io/art_crop/front/a/b/$id.jpg',
    },
  };
}

http.Response reply(List<Object> data, {List<Object> missing = const []}) =>
    http.Response.bytes(
      utf8.encode(
        jsonEncode({'object': 'list', 'data': data, 'not_found': missing}),
      ),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

List<Map<String, String>> identifiers(String body) =>
    ((jsonDecode(body) as Map)['identifiers'] as List)
        .map((item) => Map<String, String>.from(item as Map))
        .toList();

Map<String, Object> resolveFake(Map<String, String> id) {
  final name = id['name'];
  final number = id['collector_number'] == null
      ? int.parse(name!.split(' ').last)
      : int.parse(id['collector_number']!);
  return fakeCard(name ?? 'Carta $number', number, set: id['set'] ?? 'syn');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('TXT import accepts UTF-8 BOM and preserves sections', () async {
    const raw = 'Commander\n1 Árvore\nDeck\n2 Carta 2';
    final encoded = utf8.encode('\ufeff$raw');
    final text = await readDeckImportText('DECK.TXT', Stream.value(encoded));
    expect(DeckImportList.parse(text).count, 3);
    expect(DeckImportList.parse(text).lines.first.name, 'Árvore');
  });

  test(
    'TXT rejects invalid UTF-8, extension, size and parser limits',
    () async {
      for (final (name, chunks) in [
        ('deck.csv', [utf8.encode('1 Carta 1')]),
        (
          'deck.txt',
          [
            [0xff, 0xfe],
          ],
        ),
        ('deck.txt', [List<int>.filled(192004, 65)]),
        ('deck.txt', [utf8.encode('Carta sem quantidade')]),
        ('deck.txt', [utf8.encode(List.filled(501, '1 Carta 1').join('\n'))]),
      ]) {
        await expectLater(
          readDeckImportText(name, Stream.fromIterable(chunks)),
          throwsFormatException,
        );
      }
    },
  );

  test('paste parser preserves quantities and separates sections', () {
    final list = DeckImportList.parse(
      'Commander\n1 Carta 1 (SYN) 1\nDeck\n2x Carta 2\n3 Carta 2\nSideboard\n1 Carta 2',
    );
    expect(list.count, 7);
    expect(list.lines, hasLength(3));
    expect(list.lines[0].commander, isTrue);
    expect(list.lines[0].identifier, {'set': 'syn', 'collector_number': '1'});
    expect(list.lines[1].quantity, 5);
    expect(list.lines[2].sideboard, isTrue);
    for (final input in [
      '',
      'Carta sem quantidade',
      '0 Carta 1',
      '1000 Carta 1',
      'Commander\n2 Carta 1',
      'Commander\n1 Carta 1\n1 Carta 2\n1 Carta 3',
      'Commander\n1 Carta 1\nDeck\n1 Carta 1',
      '1 Carta 1\nCompanion\n1 Carta 2',
      '1 Carta 1 (ABC) 3\n1 Carta 2 (ABC) 3',
    ]) {
      expect(() => DeckImportList.parse(input), throwsFormatException);
    }
  });

  test('Moxfield markers and hyphenated collector numbers parse cleanly', () {
    final list = DeckImportList.parse(
      '1 Sol Ring (CMM) 410 *F*\n'
      '1 Rhystic Study (WOT) 25 *E*\n'
      '1 Arcane Signet (PLST) C21-263 *S*\n'
      '1 Command Tower (FIC) 365★\n'
      '\n'
      'SIDEBOARD:\n'
      '1 Swords to Plowshares (CMM) 63\n'
      '\n'
      'COMMANDER:\n'
      '1 Atraxa (2XM) 190 *F*\n',
    );
    expect(list.lines, hasLength(6));
    expect(list.lines[0].name, 'Sol Ring');
    expect(list.lines[0].identifier, {'set': 'cmm', 'collector_number': '410'});
    expect(list.lines[1].name, 'Rhystic Study');
    expect(list.lines[2].identifier, {
      'set': 'plst',
      'collector_number': 'C21-263',
    });
    expect(list.lines[3].identifier, {'set': 'fic', 'collector_number': '365'});
    expect(list.lines[4].sideboard, isTrue);
    expect(list.lines[5].commander, isTrue);
    expect(list.lines[5].name, 'Atraxa');
  });

  test('Considering and Maybeboard import separate candidates', () {
    final input = DeckImportList.parse(
      'Deck\n1 Carta 1\nConsidering\n2 Carta 1\nMaybeboard\n1 Carta 1',
    );
    expect(input.lines, hasLength(2));
    expect(input.lines.last.considering, isTrue);
    final review = DeckImportReview([
      for (final line in input.lines) DeckImportResolved(line, sample(), null),
    ]);
    final deck = review.newDeck('Candidatas');
    expect(deck.count, 1);
    expect(deck.consideringCount, 3);
    expect(deck.considering.single.id, isNot(deck.cards.single.id));
    expect(
      DeckLibrary.decode(DeckLibrary.encode([deck])).single.toJson(),
      deck.toJson(),
    );
  });

  test(
    'legacy printing data is completed exactly once without changing its row',
    () async {
      final legacy = LocalDeck.create('Legado').changeCard(sample(), 1);
      final row = legacy.cards.single;
      int calls = 0;
      final catalog = DeckImportCatalog(
        post: (uri, headers, body) async {
          calls++;
          expect(identifiers(body), [
            {'set': 'abc', 'collector_number': '1'},
          ]);
          return reply([
            {
              ...fakeCard(row.card.catalogName, 1, set: 'abc'),
              'cmc': 3.5,
              'colors': ['U'],
              'color_identity': ['U'],
            },
          ]);
        },
      );
      final confirmed = await catalog.completeAnalysis(legacy);
      final next = legacy.withAnalysisMetadata(confirmed);
      final restored = DeckLibrary.decode(DeckLibrary.encode([next])).single;
      expect(calls, 1);
      expect(restored.revision, legacy.revision + 1);
      expect(restored.cards.single.id, row.id);
      expect(restored.cards.single.card.source, row.card.source);
      expect(restored.cards.single.card.image, row.card.image);
      expect(restored.count, 1);
      expect(analyzeDeck(restored).active.meanMana, 3.5);
      expect(analyzeDeck(restored).active.colors[DeckAnalysisColor.blue], 1);
      expect(await catalog.completeAnalysis(restored), isEmpty);
      expect(calls, 1);
    },
  );

  testWidgets(
    'analysis completes legacy metadata through explicit local save',
    (tester) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final legacy = LocalDeck.create('Legado na análise')
          .changeCard(sample(), 1);
      await DeckLibrary.save([legacy], expected: const []);
      var calls = 0;
      final catalog = DeckImportCatalog(
        post: (_, _, body) async {
          calls++;
          expect(identifiers(body), [
            {'set': 'abc', 'collector_number': '1'},
          ]);
          return reply([
            {
              ...fakeCard(sample().catalogName, 1, set: 'abc'),
              'cmc': 2,
              'colors': ['U'],
              'color_identity': ['U'],
            },
          ]);
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MiaugicDecksPage(importCatalog: catalog)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(legacy.name));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deck-analysis-open')));
      await tester.pumpAndSettle();
      expect(find.text('Mana média: indisponível'), findsOneWidget);
      expect(calls, 0);
      final button = find.text('Completar dados das cartas (até 75)');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(find.text('Mana média: 2,00'), findsOneWidget);
      // The recovered blue card appears in both the color chart and curve.
      expect(find.text('Azul: 1'), findsNWidgets(2));
      expect(button, findsNothing);
      final saved = (await DeckLibrary.load()).single;
      expect(saved.cards.single.id, legacy.cards.single.id);
      expect(saved.cards.single.card.analysisMetadata?.manaValue, 2);
      expect(tester.takeException(), isNull);
    },
  );

  test('100-card list resolves in two bounded batches, no ordering dependence and distinct sideboard', () async {
    final input = DeckImportList.parse(
      [
        'Commander',
        '1 Carta 1 (SYN) 1',
        'Deck',
        for (var i = 2; i <= 100; i++) '1 Carta $i',
        'Sideboard',
        '2 Carta 2',
      ].join('\n'),
    );
    final sizes = <int>[];
    final waits = <Duration>[];
    final catalog = DeckImportCatalog(
      delay: (duration) async => waits.add(duration),
      post: (uri, headers, body) async {
        expect(uri.toString(), 'https://api.scryfall.com/cards/collection');
        expect(headers['Content-Type'], 'application/json');
        final items = identifiers(body);
        sizes.add(items.length);
        expect(items, everyElement(isNot(contains('quantity'))));
        return reply(items.reversed.map(resolveFake).toList());
      },
    );
    final review = await catalog.resolve(input);
    expect(review.complete, isTrue);
    expect(sizes, [75, 25]);
    expect(waits.single.inMilliseconds, greaterThanOrEqualTo(500));
    final deck = review.newDeck('Commander');
    expect(deck.count, 100);
    expect(deck.commander?.card.name, 'Carta 1');
    expect(deck.commander?.card.source.path, '/card/syn/1/card');
    expect(deck.sideboardCount, 2);
    expect(deck.sideboard.single.card.name, 'Carta 2');
    expect(deck.sideboard.single.id, isNot(deck.cards[1].id));

    final existing = LocalDeck.create('Manual').changeCard(sample(), 1);
    final storage = FakeDeckStorage(DeckLibrary.encode([existing]));
    expect(jsonDecode(storage.persisted!)['schema'], 1);
    await DeckLibrary.save(
      [existing, deck],
      expected: [existing],
      storage: storage,
    );
    expect(jsonDecode(storage.persisted!)['schema'], 2);
    final restored = await DeckLibrary.load(storage: storage);
    expect(restored.first.toJson(), existing.toJson());
    final imported = restored.last;
    final renamed = imported.rename('Novo');
    final changed = renamed.changeCard(sample(), 1);
    expect(changed.sideboard.single.toJson(), deck.sideboard.single.toJson());
    expect(
      changed.changeReserve(changed.sideboard.single, -1).sideboardCount,
      1,
    );
    expect(imported.sideboardCount, 2);
    expect(
      () => imported.chooseCommander(imported.sideboard.single.id),
      throwsFormatException,
    );
    await expectLater(
      DeckLibrary.save([existing], expected: [existing], storage: storage),
      throwsA(isA<DeckSaveUncertain>()),
    );
    expect((await DeckLibrary.load(storage: storage)).last.id, imported.id);
  });

  test(
    'explicit candidate or confirmed partial import may save 99 or 101',
    () async {
      final input = DeckImportList.parse(
        'Commander\n1 Carta 1\nDeck\n98 Carta 2\n2 Nome incompleto',
      );
      final review = await DeckImportCatalog(
        post: (_, _, body) async {
          final items = identifiers(body);
          return reply(
            items.take(2).map(resolveFake).toList(),
            missing: [items.last],
          );
        },
      ).resolve(input);
      expect(review.complete, isFalse);
      expect(review.unresolved.single.line.quantity, 2);
      final partial = review.resolvedOnly!.newDeck('Parcial');
      expect(partial.count, 99);
      final raw = fakeCard('Carta 3', 3);
      final selected = (await DeckImportCatalog(
        post: (_, _, _) async => reply([raw]),
      ).resolve(DeckImportList.parse('1 Carta 3'))).rows.single.card!;
      final full = review.chooseCandidate(2, selected).newDeck('Completo');
      expect(full.count, 101);
      expect(full.commander?.card.catalogName, 'Carta 1');
      expect(full.cards.last.quantity, 2);
      expect(review.rows.last.card, isNull);
      expect(
        DeckLibrary.decode(DeckLibrary.encode([partial, full]))
            .map((d) => d.count),
        [99, 101],
      );
    },
  );

  test(
    'partial import cannot silently omit a commander or all active cards',
    () {
      for (final raw in [
        'Commander\n1 Falta\nDeck\n1 Carta 2',
        'Deck\n1 Falta\nSideboard\n1 Carta 2',
      ]) {
        final input = DeckImportList.parse(raw);
        final review = DeckImportReview([
          DeckImportResolved(input.lines.first, null, 'Carta não encontrada'),
          DeckImportResolved(input.lines.last, sample(), null),
        ]);
        expect(review.resolvedOnly, isNull);
      }
    },
  );

  test('different printings of one Oracle in a section are blocked, across sections preserved', () async {
    Future<DeckImportReview> run(String raw) => DeckImportCatalog(
      post: (_, _, body) async {
        final cards = identifiers(body)
            .map((id) => fakeCard('Carta 1', 1, set: id['set']!, oracle: 1))
            .toList();
        return reply(cards);
      },
    ).resolve(DeckImportList.parse(raw));

    final conflict = await run('1 Carta 1 (SYN) 1\n1 Carta 1 (ALT) 1');
    expect(conflict.complete, isFalse);
    expect(() => conflict.newDeck('Conflito'), throwsFormatException);
    final separate = await run(
      '1 Carta 1 (SYN) 1\nSideboard\n1 Carta 1 (ALT) 1',
    );
    expect(separate.complete, isTrue);
    final deck = separate.newDeck('Separado');
    expect(deck.cards.single.card.source.path, '/card/syn/1/card');
    expect(deck.sideboard.single.card.source.path, '/card/alt/1/card');
  });

  test(
    'not_found and partial network failures never create a partial deck',
    () async {
      final missed = await DeckImportCatalog(
        post: (_, _, body) async {
          final items = identifiers(body);
          return reply([resolveFake(items.last)], missing: [items.first]);
        },
      ).resolve(DeckImportList.parse('1 Carta 1\n1 Carta 2'));
      expect(missed.rows.first.card, isNull);
      expect(missed.rows.last.card?.name, 'Carta 2');
      expect(missed.complete, isFalse);
      expect(() => missed.newDeck('Incompleto'), throwsFormatException);

      var calls = 0;
      final partial =
          await DeckImportCatalog(
            delay: (_) async {},
            post: (_, _, body) async {
              if (++calls == 2) return http.Response('', 503);
              return reply(identifiers(body).map(resolveFake).toList());
            },
          ).resolve(
            DeckImportList.parse(
              [for (var i = 1; i <= 200; i++) '1 Carta $i'].join('\n'),
            ),
          );
      expect(calls, 2);
      expect(partial.rows, hasLength(200));
      expect(partial.complete, isFalse);
      expect(() => partial.newDeck('Incompleto'), throwsFormatException);
    },
  );

  test(
    'localized unresolved item never discards other confirmed rows',
    () async {
      final requests = <String>[];
      final catalog = DeckImportCatalog(
        delay: (_) async {},
        post: (_, _, body) async {
          requests.add('collection');
          return reply([
            fakeCard('Carta 1', 1),
            fakeCard('Gisa, Glorious Resurrector', 2),
            fakeCard("Witch's Cottage", 3),
          ]);
        },
        getNamed: (uri, _) async {
          requests.add(uri.queryParameters['exact']!);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                ...fakeCard('Gisa, Glorious Resurrector', 2),
                'printed_name': 'Gisa, Ressuscitadora Gloriosa',
              }),
            ),
            200,
          );
        },
      );
      final review = await catalog.resolve(
        DeckImportList.parse(
          '1 Carta 1\n1 Gisa, Ressuscitadora Gloriosa\n1 Witch’s Cottage',
        ),
      );
      expect(requests, ['collection', 'Gisa, Ressuscitadora Gloriosa']);
      expect(review.complete, isTrue);
      expect(review.newDeck('Localizado').count, 3);
    },
  );

  test(
    'collection coalesces aliases and omits not_found without losing matches',
    () async {
      final review = await DeckImportCatalog(
        post: (_, _, _) async => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'object': 'list',
              'data': [
                {...fakeCard('Carta 1', 1), 'printed_name': 'Carta Um'},
                fakeCard('Carta 2', 2),
              ],
            }),
          ),
          200,
        ),
      ).resolve(DeckImportList.parse('1 Carta 1\n1 Carta Um\n1 Carta 2'));
      expect(review.complete, isTrue);
      expect(review.newDeck('Alias').count, 3);
      expect(review.newDeck('Alias').cards.length, 2);
    },
  );

  test('retry only unresolved names and retain successful batch', () async {
    var now = DateTime.utc(2026, 12, 27);
    var calls = 0;
    final catalog = DeckImportCatalog(
      now: () => now,
      delay: (_) async {},
      post: (_, _, body) async {
        calls++;
        final items = identifiers(body);
        if (calls == 1) {
          return reply([resolveFake(items.first)], missing: [items.last]);
        }
        expect(items, [
          {'name': 'Carta 2'},
        ]);
        return reply([resolveFake(items.single)]);
      },
    );
    final input = DeckImportList.parse('1 Carta 1\n1 Carta 2');
    final first = await catalog.resolve(input);
    expect(first.complete, isFalse);
    expect(first.rows.first.card, isNotNull);
    now = now.add(const Duration(seconds: 1));
    final second = await catalog.resolve(input, previous: first);
    expect(second.complete, isTrue);
    expect(calls, 2);
  });

  test(
    'bounded named fallback visits sixth unresolved row on next consult',
    () async {
      var now = DateTime.utc(2026, 12, 27);
      final attempts = <String>[];
      final catalog = DeckImportCatalog(
        now: () => now,
        delay: (_) async {},
        post: (_, _, body) async => reply([], missing: identifiers(body)),
        getNamed: (uri, _) async {
          final name = uri.queryParameters['exact']!;
          attempts.add(name);
          if (name != 'Carta 6') return http.Response('', 404);
          return http.Response.bytes(
            utf8.encode(jsonEncode(fakeCard(name, 6))),
            200,
          );
        },
      );
      final input = DeckImportList.parse(
        [for (var i = 1; i <= 6; i++) '1 Carta $i'].join('\n'),
      );
      final first = await catalog.resolve(input);
      expect(attempts, [for (var i = 1; i <= 5; i++) 'Carta $i']);
      expect(first.complete, isFalse);
      now = now.add(const Duration(seconds: 1));
      final second = await catalog.resolve(input, previous: first);
      expect(attempts, [for (var i = 1; i <= 6; i++) 'Carta $i']);
      expect(second.rows.last.card?.name, 'Carta 6');
      expect(second.complete, isFalse);
    },
  );

  test('fallback cannot accept a different unconfirmed name', () async {
    final catalog = DeckImportCatalog(
      delay: (_) async {},
      post: (_, _, body) async => reply([], missing: identifiers(body)),
      getNamed: (_, _) async =>
          http.Response(jsonEncode(fakeCard('Outra Carta', 2)), 200),
    );
    final review = await catalog.resolve(DeckImportList.parse('1 Carta 1'));
    expect(review.complete, isFalse);
    expect(review.rows.single.card, isNull);
  });

  test(
    'rate limit stops batches and cannot be retried during the requested wait',
    () async {
      var calls = 0;
      var now = DateTime.utc(2026, 12, 26);
      final catalog = DeckImportCatalog(
        now: () => now,
        delay: (_) async {},
        post: (_, _, _) async {
          calls++;
          return http.Response('', 429, headers: {'retry-after': '7200'});
        },
      );
      final input = DeckImportList.parse(
        [for (var i = 1; i <= 100; i++) '1 Carta $i'].join('\n'),
      );
      final review = await catalog.resolve(input);
      expect(review.complete, isFalse);
      expect(calls, 1);
      now = now.add(const Duration(hours: 1));
      await expectLater(catalog.resolve(input), throwsFormatException);
      expect(calls, 1);
    },
  );

  test('explicit printing mismatch, malformed catalog and transport exception are not accepted', () async {
    final input = DeckImportList.parse('1 Carta 1 (SYN) 1');
    for (final post in <DeckCollectionPost>[
      (_, _, _) async => reply([fakeCard('Carta 1', 2)]),
      (_, _, _) async => reply([fakeCard('Outra Carta', 1)]),
      (_, _, _) async => http.Response('invalid', 200),
      (_, _, _) async => throw StateError('offline'),
    ]) {
      final review = await DeckImportCatalog(post: post).resolve(input);
      expect(review.complete, isFalse);
      expect(() => review.newDeck('Incompleto'), throwsFormatException);
    }
  });

  test('failed import write leaves original snapshot unchanged', () async {
    final existing = LocalDeck.create('Manual');
    final original = DeckLibrary.encode([existing]);
    final storage = FakeDeckStorage(original)..fail = true;
    final review = await DeckImportCatalog(
      post: (_, _, _) async => reply([fakeCard('Carta 1', 1)]),
    ).resolve(DeckImportList.parse('1 Carta 1'));
    await expectLater(
      DeckLibrary.save(
        [existing, review.newDeck('Importado')],
        expected: [existing],
        storage: storage,
      ),
      throwsA(isA<DeckSaveUncertain>()),
    );
    expect(storage.persisted, original);
  });

  testWidgets('cancel while checking list leaves persisted decks untouched', (
    tester,
  ) async {
    final pending = Completer<http.Response>();
    var calls = 0;
    final catalog = DeckImportCatalog(
      post: (_, _, _) {
        calls++;
        return pending.future;
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MiaugicDecksPage(importCatalog: catalog)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deck-library-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importar lista de deck'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('deck-import-name')),
      'Importado',
    );
    await tester.enterText(
      find.byKey(const Key('deck-import-list')),
      '1 Carta 1',
    );
    final consult = find.text('Consultar cartas');
    await tester.ensureVisible(consult);
    await tester.tap(consult);
    await tester.pump();
    expect(calls, 1);
    await tester.tap(find.text('Cancelar'));
    pending.complete(reply([fakeCard('Carta 1', 1)]));
    await tester.pumpAndSettle();
    expect(await DeckLibrary.load(), isEmpty);
    expect(find.text('Importado'), findsNothing);
  });

  testWidgets(
    'partial import lists omitted quantities and requires confirmation',
    (tester) async {
      final catalog = DeckImportCatalog(
        post: (_, _, body) async {
          final items = identifiers(body);
          return reply([resolveFake(items.first)], missing: [items.last]);
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MiaugicDecksPage(importCatalog: catalog)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('deck-library-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Importar lista de deck'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('deck-import-name')),
        'Parcial',
      );
      await tester.enterText(
        find.byKey(const Key('deck-import-list')),
        '99 Carta 1\n2 Carta 2',
      );
      final consult = find.text('Consultar cartas');
      await tester.ensureVisible(consult);
      await tester.tap(consult);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Salvar novo deck'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Salvar cartas resolvidas'));
      await tester.pumpAndSettle();
      expect(find.text('Salvar apenas cartas resolvidas?'), findsOneWidget);
      expect(find.widgetWithText(SelectableText, '2 Carta 2'), findsOneWidget);
      expect(await DeckLibrary.load(), isEmpty);
      await tester.tap(find.text('Voltar'));
      await tester.pumpAndSettle();
      expect(await DeckLibrary.load(), isEmpty);
      await tester.tap(find.text('Salvar cartas resolvidas'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirmar importação parcial'));
      await tester.pumpAndSettle();
      expect((await DeckLibrary.load()).single.count, 99);
    },
  );

  testWidgets('preview then explicit save imports a new deck', (tester) async {
    final catalog = DeckImportCatalog(
      post: (_, _, body) async =>
          reply(identifiers(body).map(resolveFake).toList()),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MiaugicDecksPage(importCatalog: catalog)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deck-library-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importar lista de deck'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('deck-import-name')),
      'Importado',
    );
    await tester.enterText(
      find.byKey(const Key('deck-import-list')),
      'Commander\n1 Carta 1\nDeck\n2 Carta 2',
    );
    final consult = find.text('Consultar cartas');
    await tester.ensureVisible(consult);
    await tester.tap(consult);
    await tester.pumpAndSettle();
    expect(await DeckLibrary.load(), isEmpty);
    expect(find.text('1 Carta 1 • Comandante'), findsOneWidget);
    await tester.tap(find.text('Salvar novo deck'));
    await tester.pumpAndSettle();
    final saved = (await DeckLibrary.load()).single;
    expect(saved.name, 'Importado');
    expect(saved.count, 3);
    expect(saved.commander?.card.name, 'Carta 1');
    expect(find.text('Importar novo deck'), findsNothing);
    await tester.tap(find.byKey(const Key('deck-actions-menu')));
    await tester.pumpAndSettle();
    final importAction = find.text('Importar novo deck');
    expect(importAction.hitTestable(), findsOneWidget);
    await tester.tap(importAction.hitTestable());
    await tester.pumpAndSettle();
    expect(find.text('Importar lista de deck'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect((await DeckLibrary.load()).single.toJson(), saved.toJson());
  });
}
