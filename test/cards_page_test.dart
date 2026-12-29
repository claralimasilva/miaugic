import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show ValueNotifier, debugDefaultTargetPlatformOverride, kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/cards_inline_guide.dart';
import 'package:miaugic/cards_page.dart';
import 'package:miaugic/main.dart';
import 'package:miaugic/price_history.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'learns a Portuguese print alias without another autocomplete call',
    () async {
      final calls = <Uri>[];
      final catalog = MesaArtSearch(
        get: (uri, _) async {
          calls.add(uri);
          return _cards('Sol Ring', printed: 'Anel Solar');
        },
      );
      final cards = await catalog.search('Sol Ring', catalog: true);
      expect(cards.single.name, 'Anel Solar');
      expect(cards.single.catalogName, 'Sol Ring');
      expect(await catalog.suggestCardNames('Anel'), ['Anel Solar']);
      expect(calls, hasLength(1));
    },
  );

  test('manual search can resolve an unseen Portuguese name', () async {
    final requests = <Uri>[];
    var now = DateTime.utc(2026, 12, 27);
    final catalog = MesaArtSearch(
      now: () => now,
      delay: (wait) async {
        now = now.add(wait);
      },
      get: (uri, _) async {
        requests.add(uri);
        if (requests.length == 1) return http.Response('', 404);
        return _cards('Sol Ring', printed: 'Anel Solar');
      },
    );
    final cards = await catalog.search('Anel Solar', catalog: true);
    expect(cards.single.name, 'Anel Solar');
    expect(cards.single.catalogName, 'Sol Ring');
    expect(requests.map((uri) => uri.queryParameters['q']), [
      'name:"Anel Solar" (lang:pt OR lang:en)',
      '"Anel Solar" lang:pt',
    ]);
    expect(requests.last.queryParameters['include_multilingual'], 'true');
  });

  test('Portuguese partial autocomplete suggests printed names', () async {
    final requests = <Uri>[];
    var now = DateTime.utc(2026, 12, 27);
    final catalog = MesaArtSearch(
      now: () => now,
      delay: (wait) async {
        now = now.add(wait);
      },
      get: (uri, _) async {
        requests.add(uri);
        if (uri.path == '/cards/autocomplete') {
          return http.Response(
            jsonEncode({'object': 'catalog', 'data': []}),
            200,
          );
        }
        return _cards('Sol Ring', printed: 'Anel Solar');
      },
    );
    expect(await catalog.suggestCardNames('Anel'), ['Anel Solar']);
    expect(requests.map((uri) => uri.path), [
      '/cards/autocomplete',
      '/cards/search',
    ]);
    expect(requests.last.queryParameters['q'], '"Anel" lang:pt');
    expect(requests.last.queryParameters['include_multilingual'], 'true');
    // A selected suggestion can immediately start a manual lookup without
    // bypassing the normal spacing for search endpoints.
    expect(
      (await catalog.search('Anel Solar', catalog: true)).single.catalogName,
      'Sol Ring',
    );
    expect(
      requests.last.queryParameters['q'],
      'name:"Sol Ring" (lang:pt OR lang:en)',
    );
  });

  test(
    'typo is a bounded named candidate after normal and Portuguese misses',
    () async {
      final requests = <Uri>[];
      final waits = <Duration>[];
      var now = DateTime.utc(2026, 12, 27);
      final catalog = MesaArtSearch(
        now: () => now,
        delay: (wait) async {
          waits.add(wait);
          now = now.add(wait);
        },
        get: (uri, _) async {
          requests.add(uri);
          if (uri.path != '/cards/named') return http.Response('', 404);
          final raw = jsonDecode(
            utf8.decode(
              _cards(
                'Sol Ring',
                oracle: 'ab000000-0000-0000-0000-000000000001',
              ).bodyBytes,
            ),
          ) as Map;
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'object': 'card',
                ...((raw['data'] as List).single as Map),
              }),
            ),
            200,
          );
        },
      );
      final cards = await catalog.search('Sol Rign', catalog: true);
      expect(cards.single.catalogName, 'Sol Ring');
      expect(requests.map((uri) => uri.path), [
        '/cards/search',
        '/cards/search',
        '/cards/named',
      ]);
      expect(requests.last.queryParameters, {'fuzzy': 'Sol Rign'});
      expect(
        waits,
        everyElement(greaterThanOrEqualTo(const Duration(milliseconds: 500))),
      );
      expect(waits, hasLength(2));
    },
  );

  test(
    'a Portuguese fallback rate limit prevents named candidate lookup',
    () async {
      var now = DateTime.utc(2026, 12, 27);
      final requests = <Uri>[];
      final catalog = MesaArtSearch(
        now: () => now,
        delay: (wait) async {
          now = now.add(wait);
        },
        get: (uri, _) async {
          requests.add(uri);
          return requests.length == 1
              ? http.Response('', 404)
              : http.Response('', 429, headers: {'retry-after': '90'});
        },
      );
      await expectLater(
        catalog.search('Anel Solar', catalog: true),
        throwsA(isA<MesaArtSearchProblem>()),
      );
      expect(requests, hasLength(2));
      await expectLater(
        catalog.search('Raio', catalog: true),
        throwsA(isA<MesaArtSearchProblem>()),
      );
      expect(requests, hasLength(2));
    },
  );

  test(
    'manual lookup waits for held Portuguese autocomplete and honors 429',
    () async {
      final requests = <Uri>[];
      final heldPortuguese = Completer<http.Response>();
      final enteredPortuguese = Completer<void>();
      var now = DateTime.utc(2026, 12, 27);
      final catalog = MesaArtSearch(
        now: () => now,
        delay: (wait) async {
          now = now.add(wait);
        },
        get: (uri, _) async {
          requests.add(uri);
          if (uri.path == '/cards/autocomplete') {
            return http.Response(
              jsonEncode({'object': 'catalog', 'data': []}),
              200,
            );
          }
          if (!enteredPortuguese.isCompleted) {
            enteredPortuguese.complete();
            return heldPortuguese.future;
          }
          return _cards('Sol Ring');
        },
      );
      final suggestion = catalog.suggestCardNames('Anel');
      await enteredPortuguese.future;
      now = now.add(const Duration(seconds: 1)); // past the short interval
      final manual = catalog.search('Sol Ring', catalog: true);
      final rejected = expectLater(
        manual,
        throwsA(isA<MesaArtSearchProblem>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        requests,
        hasLength(2),
      ); // No overlapping request despite elapsed spacing.
      heldPortuguese.complete(
        http.Response('', 429, headers: {'retry-after': '90'}),
      );
      expect(await suggestion, isEmpty);
      await rejected;
      expect(requests, hasLength(2));
      await expectLater(
        catalog.search('Raio', catalog: true),
        throwsA(isA<MesaArtSearchProblem>()),
      );
      expect(await catalog.suggestCardNames('Rai'), isEmpty);
      expect(requests, hasLength(2));
      now = now.add(const Duration(seconds: 91));
      expect(
        (await catalog.search('Sol Ring', catalog: true)).single.catalogName,
        'Sol Ring',
      );
      expect(requests, hasLength(3));
    },
  );

  test(
    'autocomplete stamps its outbound interval before a new search',
    () async {
      final times = <DateTime>[];
      var now = DateTime.utc(2026, 12, 27);
      final catalog = MesaArtSearch(
        now: () => now,
        delay: (wait) async {
          now = now.add(wait);
        },
        get: (uri, _) async {
          times.add(now);
          return uri.path == '/cards/autocomplete'
              ? _suggestions('Sol Ring')
              : _cards('Sol Ring');
        },
      );
      expect(await catalog.suggestCardNames('Sol'), ['Sol Ring']);
      expect(await catalog.suggestCardNames('SOL'), ['Sol Ring']);
      expect(times, hasLength(1)); // Cache does not advance the request gate.
      expect(
        (await catalog.search('Sol Ring', catalog: true)).single.catalogName,
        'Sol Ring',
      );
      expect(times, hasLength(2));
      expect(
        times.last.difference(times.first),
        greaterThanOrEqualTo(const Duration(milliseconds: 500)),
      );
    },
  );

  test('suggestion outage is safe for repeated calls', () async {
    var requests = 0;
    final outage = Completer<http.Response>();
    final catalog = MesaArtSearch(
      get: (_, _) {
        requests++;
        return outage.future;
      },
    );
    final both = Future.wait([
      catalog.suggestCardNames('dea'),
      catalog.suggestCardNames('DEA'),
    ]);
    outage.completeError(StateError('Scryfall indisponível'));
    expect(await both, [<String>[], <String>[]]);
    expect(requests, 1);
  });

  test(
    'autocomplete queues only the latest request and reuses cache',
    () async {
      final first = Completer<http.Response>();
      final requests = <String>[];
      final catalog = MesaArtSearch(
        get: (uri, _) async {
          final name = uri.queryParameters['q']!;
          requests.add(name);
          if (name == 'yur') return first.future;
          return _suggestions('Yuriko');
        },
      );
      final older = catalog.suggestCardNames('yur');
      var stillCurrent = true;
      final superseded = catalog.suggestCardNames(
        'yuri',
        stillCurrent: () => stillCurrent,
      );
      stillCurrent = false;
      final latest = catalog.suggestCardNames('yurik');
      expect(requests, ['yur']);
      first.complete(_suggestions('Yurei'));
      expect(await older, ['Yurei']);
      expect(await superseded, isEmpty);
      expect(await latest, ['Yuriko']);
      expect(requests, ['yur', 'yurik']);
      expect(catalog.cachedCardSuggestions('YURIK'), ['Yuriko']);
      expect(requests, ['yur', 'yurik']);
    },
  );

  testWidgets('Cartas searches on submit and preserves the table on rotation', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final request = Completer<http.Response>();
    final calls = <Uri>[];
    final links = <Uri>[];
    await tester.pumpWidget(
      MiaugicApp(
        cardSearch: MesaArtSearch(
          get: (uri, _) {
            calls.add(uri);
            return request.future;
          },
        ),
        openCardLink: (uri) async {
          links.add(uri);
          return true;
        },
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('player-plus-1')));
    await tester.pumpAndSettle();
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      nav.destinations.cast<NavigationDestination>().map(
        (entry) => entry.label,
      ),
      ['Cartas', 'Mesão', 'Regras', 'Decks'],
    );
    await tester.tap(find.text('Cartas'));
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('miaugic-cards-search'));
    await tester.enterText(search, 'Raio');
    expect(calls, isEmpty);
    await tester.tap(find.text('Buscar carta'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      calls.single.queryParameters['q'],
      'name:"Raio" (lang:pt OR lang:en)',
    );

    request.complete(
      http.Response(
        jsonEncode({
          'object': 'list',
          'data': [
            {
              'name': 'Lightning Bolt',
              'printed_name': 'Raio',
              'lang': 'pt',
              'set_name': 'Magic 2010',
              'artist': 'Test artist',
              'scryfall_uri': 'https://scryfall.com/card/m10/146/pt/raio',
              'image_uris': {
                'art_crop':
                    'https://cards.scryfall.io/art_crop/front/a/b/'
                    'ab000000-0000-0000-0000-000000000001.jpg',
              },
            },
          ],
        }),
        200,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Raio'), findsWidgets);
    expect(find.text('Lightning Bolt'), findsOneWidget);
    expect(find.text('Magic 2010 · M10 · nº 146'), findsNothing);

    await tester.tap(find.text('Ver na LigaMagic'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Consultar preço'), findsNothing);
    expect(links.single.host, 'www.ligamagic.com.br');
    expect(links.single.queryParameters['card'], 'Lightning Bolt');

    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsNothing);
    expect(search, findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('player-life-1'))).data,
      '41',
    );
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(search, findsOneWidget);
    expect(find.text('Lightning Bolt'), findsOneWidget);
    expect(calls, hasLength(1));
  }, skip: kIsWeb);

  testWidgets('explicit inline choice gets both finishes once', (tester) async {
    tester.view.physicalSize = const Size(650, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final queries = <Map<String, String>>[];
    final links = <Uri>[];
    await tester.pumpWidget(
      _screen(
        get: (_, _) async => _cards('Deadpool, Trading Card'),
        lookup: (card) async {
          queries.add(card);
          return _guide('Deadpool, Trading Card');
        },
        open: (uri) async {
          links.add(uri);
          return true;
        },
      ),
    );
    await tester.enterText(_searchField, 'Deadpool');
    expect(queries, isEmpty);
    await tester.tap(find.text('Buscar carta'));
    await tester.pumpAndSettle();
    expect(queries, isEmpty);
    await tester.tap(find.text('Consultar preço'));
    await tester.pumpAndSettle();
    expect(queries.single, {
      'mode': 'cheapest_edition',
      'name': 'Deadpool, Trading Card',
      'finish': 'both',
    });
    expect(find.text('Normal · R\$ 7,50'), findsOneWidget);
    expect(find.text('Foil · R\$ 19,95'), findsOneWidget);
    final normal = tester.getCenter(find.text('Normal · R\$ 7,50'));
    final foil = tester.getCenter(find.text('Foil · R\$ 19,95'));
    expect(normal.dy, foil.dy);
    expect(normal.dx, lessThan(foil.dx));
    expect(find.byKey(const ValueKey('ABC')), findsOneWidget);
    expect(find.byKey(const ValueKey('DEF')), findsOneWidget);
    expect(find.textContaining('Referência anterior em cache'), findsOneWidget);
    expect(find.text('Fixture normal'), findsNothing);
    const normalEdition = 'Fixture normal (ABC) · nº 123';
    const foilEdition = 'Fixture foil (DEF) · nº 23';
    Finder editionTooltip(String label) => find.byWidgetPredicate(
      (widget) => widget is Tooltip && widget.message == label,
    );
    final normalTooltip = editionTooltip(normalEdition);
    final foilTooltip = editionTooltip(foilEdition);
    expect(
      find.descendant(
        of: normalTooltip,
        matching: find.byKey(const ValueKey('ABC')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: foilTooltip,
        matching: find.byKey(const ValueKey('DEF')),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('ABC')));
    await tester.pumpAndSettle();
    expect(find.text(normalEdition, findRichText: true), findsWidgets);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ver na LigaMagic'));
    await tester.pumpAndSettle();
    expect(links.single.queryParameters['card'], 'Deadpool, Trading Card');
    expect(find.byType(AlertDialog), findsNothing);
    expect(queries.length, 1);
  });

  testWidgets('inline prices wrap on narrow cards without losing set icons', (
    tester,
  ) async {
    const name = 'Sol Ring';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 190,
              child: CardsInlineGuide(
                price: CardsGuidePrice.parse(_guide(name), name),
                setSymbol: (code) => Icon(Icons.star, key: ValueKey(code)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final normal = tester.getCenter(find.text('Normal · R\$ 7,50'));
    final foil = tester.getCenter(find.text('Foil · R\$ 19,95'));
    expect(normal.dy, lessThan(foil.dy));
    expect(find.byKey(const ValueKey('ABC')), findsOneWidget);
    expect(find.byKey(const ValueKey('DEF')), findsOneWidget);
    expect(
      find.textContaining('Referência anterior em cache · '),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Scryfall typing never quotes; choosing a suggestion may', (
    tester,
  ) async {
    final calls = <Uri>[];
    final quotes = <Map<String, String>>[];
    final old = Completer<http.Response>();
    await tester.pumpWidget(
      _screen(
        get: (uri, _) async {
          calls.add(uri);
          if (uri.path == '/cards/search') {
            return _cards('Deadpool, Trading Card');
          }
          if (uri.queryParameters['q'] == 'dea') return old.future;
          return http.Response(
            jsonEncode({
              'object': 'catalog',
              'data': ['Deadpool, Trading Card'],
            }),
            200,
          );
        },
        lookup: (card) async {
          quotes.add(card);
          return _guide('Deadpool, Trading Card');
        },
      ),
    );
    await tester.enterText(_searchField, 'de');
    await tester.pump(const Duration(milliseconds: 360));
    expect(calls, isEmpty);
    await tester.enterText(_searchField, 'dea');
    await tester.pump(const Duration(milliseconds: 199));
    expect(find.text('Buscando sugestões…'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(calls.single.path, '/cards/autocomplete');
    await tester.enterText(_searchField, 'dead');
    old.complete(
      http.Response(
        jsonEncode({
          'object': 'catalog',
          'data': ['Outdated suggestion'],
        }),
        200,
      ),
    );
    await tester.pump();
    expect(find.text('Outdated suggestion'), findsNothing);
    await tester.pump(const Duration(milliseconds: 360));
    await tester.pumpAndSettle();
    expect(quotes, isEmpty);
    await tester.tap(find.text('Deadpool, Trading Card'));
    await tester.pumpAndSettle();
    expect(quotes.single['finish'], 'both');
    expect(find.text('Normal · R\$ 7,50'), findsOneWidget);
  });

  testWidgets('late inline quote cannot attach to a newer search', (
    tester,
  ) async {
    final old = Completer<Object?>();
    var quotes = 0;
    await tester.pumpWidget(
      _screen(
        get: (uri, _) async => _cards(
          uri.queryParameters['q']!.contains('Deadpool')
              ? 'Deadpool'
              : 'Sol Ring',
        ),
        lookup: (_) {
          quotes++;
          return old.future;
        },
      ),
    );
    await tester.enterText(_searchField, 'Deadpool');
    await tester.tap(find.text('Buscar carta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Consultar preço'));
    await tester.pump();
    expect(quotes, 1);
    await tester.enterText(_searchField, 'Sol Ring');
    await tester.pump(const Duration(milliseconds: 160));
    await tester.tap(find.text('Buscar carta'));
    await tester.pumpAndSettle();
    old.complete(_guide('Deadpool'));
    await tester.pumpAndSettle();
    expect(find.text('Sol Ring'), findsWidgets);
    expect(find.text('Normal · R\$ 7,50'), findsNothing);
    expect(quotes, 1);
  });

  testWidgets('suggestions sit between the outlined field and search', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final paths = <String>[];
    var quotes = 0;
    await tester.pumpWidget(
      _screen(
        get: (uri, _) async {
          paths.add(uri.path);
          return uri.path == '/cards/autocomplete'
              ? _suggestions('Yuriko, the Tiger\'s Shadow')
              : _cards(
                  'Yuriko',
                  oracle: 'ab000000-0000-0000-0000-000000000001',
                );
        },
        lookup: (_) async {
          quotes++;
          return null;
        },
      ),
    );
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(_searchField);
    expect(
      field.decoration!.floatingLabelBehavior,
      FloatingLabelBehavior.always,
    );
    expect(field.decoration!.enabledBorder, isA<OutlineInputBorder>());
    expect(field.decoration!.labelText, 'Nome da carta');
    expect(find.text('Nome da carta'), findsWidgets);

    const panelKey = ValueKey('miaugic-card-suggestions');
    const buttonKey = ValueKey('miaugic-cards-submit');
    final panel = find.byKey(panelKey);
    final button = find.byKey(buttonKey);
    await tester.enterText(_searchField, 'Yur');
    await tester.pump();
    expect(find.text('Buscando sugestões…'), findsOneWidget);
    expect(paths, isEmpty);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(paths, ['/cards/autocomplete']);
    expect(find.text('Sugestões do Scryfall'), findsOneWidget);
    final suggestion = find.widgetWithText(
      ListTile,
      "Yuriko, the Tiger's Shadow",
    );
    expect(suggestion.hitTestable(), findsOneWidget);
    expect(
      tester.getBottomLeft(_searchField).dy,
      lessThan(tester.getTopLeft(panel).dy),
    );
    expect(
      tester.getBottomLeft(panel).dy,
      lessThan(tester.getTopLeft(button).dy),
    );
    expect(button.hitTestable(), findsOneWidget);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(paths, ['/cards/autocomplete', '/cards/search']);
    expect(find.widgetWithText(Card, 'Yuriko'), findsOneWidget);
    expect(panel, findsNothing);
    expect(quotes, 0);
  });

  testWidgets('submit ignores a late suggestion and never quotes', (
    tester,
  ) async {
    final lateSuggestion = Completer<http.Response>();
    final paths = <String>[];
    var quotes = 0;
    await tester.pumpWidget(
      _screen(
        get: (uri, _) async {
          paths.add(uri.path);
          if (uri.path == '/cards/autocomplete') return lateSuggestion.future;
          return _cards('Yuriko');
        },
        lookup: (_) async {
          quotes++;
          return null;
        },
      ),
    );
    await tester.enterText(_searchField, 'Yuri');
    await tester.pump(const Duration(milliseconds: 200));
    expect(paths, ['/cards/autocomplete']);
    await tester.tap(find.text('Buscar carta'));
    await tester.pumpAndSettle();
    expect(find.text('Yuriko'), findsOneWidget);
    lateSuggestion.complete(_suggestions('Sugestão antiga'));
    await tester.pumpAndSettle();
    expect(find.text('Sugestão antiga'), findsNothing);
    expect(find.text('Buscando sugestões…'), findsNothing);
    expect(paths, ['/cards/autocomplete', '/cards/search']);
    expect(quotes, 0);
  });

  testWidgets(
    'favorites restore offline, filter, open and remove without quotes',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var requests = 0;
      var quotes = 0;
      var offline = false;
      final links = <Uri>[];
      Widget screen() => _screen(
        get: (uri, _) async {
          requests++;
          if (offline) throw StateError('Offline');
          final land = uri.queryParameters['q']!.contains('Island');
          return _cards(
            land ? 'Island' : 'Yuriko',
            oracle: land
                ? 'ab000000-0000-0000-0000-000000000002'
                : 'ab000000-0000-0000-0000-000000000001',
            type: land ? 'Basic Land — Island' : 'Legendary Creature — Ninja',
          );
        },
        lookup: (_) async {
          quotes++;
          return null;
        },
        open: (uri) async {
          links.add(uri);
          return true;
        },
      );

      Finder card(String name) => find.widgetWithText(Card, name);
      Finder action(Finder parent, Finder child) =>
          find.descendant(of: parent, matching: child);
      Finder category(String label) => find.widgetWithText(ChoiceChip, label);
      final favoritesTab = action(
        find.byType(SegmentedButton<bool>),
        find.text('Favoritos'),
      );
      Future<void> tapVisible(Finder finder) async {
        expect(finder, findsOneWidget);
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        expect(finder.hitTestable(), findsOneWidget);
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      for (final name in ['Yuriko', 'Island']) {
        await tester.enterText(_searchField, name);
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        final result = card(name);
        expect(result, findsOneWidget);
        await tapVisible(action(result, find.byTooltip('Favoritar carta')));
        expect(
          action(result, find.byTooltip('Remover dos favoritos')),
          findsOneWidget,
        );
      }
      expect(requests, 2);

      offline = true;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      await tapVisible(favoritesTab);
      expect(category('Todos'), findsOneWidget);
      expect(card('Yuriko'), findsOneWidget);
      expect(card('Island'), findsOneWidget);

      await tapVisible(category('Criaturas'));
      final favorite = card('Yuriko');
      expect(favorite, findsOneWidget);
      expect(
        action(favorite, find.text('Secret Lair Drop · SLD · nº 1753')),
        findsOneWidget,
      );
      expect(card('Island'), findsNothing);
      await tapVisible(action(favorite, find.text('Ver na LigaMagic')));
      expect(links.single.queryParameters['card'], 'Yuriko');
      await tapVisible(
        action(favorite, find.byTooltip('Remover dos favoritos')),
      );
      expect(category('Criaturas'), findsNothing);
      expect(category('Terrenos'), findsOneWidget);
      expect(card('Island'), findsOneWidget);
      expect(card('Yuriko'), findsNothing);
      expect(requests, 2);
      expect(quotes, 0);
    },
  );

  testWidgets('inline prices disappear on account change', (tester) async {
    final scope = ValueNotifier<Object>(Object());
    addTearDown(scope.dispose);
    await tester.pumpWidget(
      _screen(
        get: (_, _) async => _cards('Deadpool'),
        lookup: (_) async => _guide('Deadpool'),
        priceScope: scope,
      ),
    );
    await tester.enterText(_searchField, 'Deadpool');
    await tester.tap(find.text('Buscar carta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Consultar preço'));
    await tester.pumpAndSettle();
    expect(find.text('Normal · R\$ 7,50'), findsOneWidget);
    scope.value = Object();
    await tester.pumpAndSettle();
    expect(find.text('Normal · R\$ 7,50'), findsNothing);
    expect(find.text('Ver na LigaMagic'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('editing during search discards the obsolete response', (
    tester,
  ) async {
    final requests = <String, Completer<http.Response>>{};
    await tester.pumpWidget(
      _screen(
        get: (uri, _) => requests
            .putIfAbsent(
              uri.queryParameters['q']!,
              Completer<http.Response>.new,
            )
            .future,
        lookup: (_) async => null,
      ),
    );
    final search = find.text('Buscar carta');
    await tester.enterText(_searchField, 'Deadpool');
    await tester.tap(search);
    await tester.pump();
    final obsolete = requests.values.single;
    await tester.enterText(_searchField, 'Sol Ring');
    await tester.pump();
    await tester.tap(search);
    await tester.pump();
    expect(requests, hasLength(1));

    obsolete.complete(_cards('Deadpool'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(requests, hasLength(2));
    expect(find.text('Deadpool'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    requests.values.last.complete(_cards('Sol Ring'));
    await tester.pumpAndSettle();
    expect(find.text('Sol Ring'), findsWidgets);
    expect(find.text('Deadpool'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('long search results build on scroll', (tester) async {
    final response = jsonDecode(_cards('Carta').body) as Map;
    final template = (response['data'] as List).single as Map;
    response['data'] = [
      for (var index = 0; index < 8; index++)
        {
          ...template,
          'name': 'Carta $index',
          'scryfall_uri': 'https://scryfall.com/card/sld/$index/carta',
        },
    ];
    await tester.pumpWidget(
      _screen(
        get: (_, _) async => http.Response(jsonEncode(response), 200),
        lookup: (_) async => null,
      ),
    );
    await tester.enterText(_searchField, 'Carta');
    await tester.tap(find.text('Buscar carta'));
    await tester.pumpAndSettle();
    expect(find.text('Carta 0'), findsOneWidget);
    final last = find.text('Carta 7');
    expect(last, findsNothing);
    await tester.scrollUntilVisible(
      last,
      390,
      scrollable: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollable && widget.axisDirection == AxisDirection.down,
      ),
    );
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
  });

  testWidgets(
    'history respects account scope and reports a failed save without hiding price',
    (tester) async {
      const ownerA =
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
      const ownerB =
          'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
      const ownerWithInvalidHistory =
          'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
      final invalidKey = PriceHistory.keyFor(ownerWithInvalidHistory);
      SharedPreferences.setMockInitialValues({
        invalidKey: 'histórico inválido',
      });
      final scope = ValueNotifier<Object>(Object());
      addTearDown(scope.dispose);
      var owner = ownerA;
      var permit = false;
      var lookups = 0;
      await PriceHistory.record(ownerA, 'Deadpool', [
        PriceSample(
          source: PriceSource.ligaMagic,
          finish: 'Normal',
          cents: 9900,
          observedAt: DateTime.utc(2026, 1, 1),
          editionCode: 'LEA',
          editionNumber: '161',
          language: 'en',
        ),
      ], stillAllowed: () => true);
      await tester.pumpWidget(
        _screen(
          get: (_, _) async => _cards('Deadpool'),
          lookup: (_) async {
            lookups++;
            return _guide('Deadpool');
          },
          priceScope: scope,
          authorizePrices: () async => permit,
          priceHistoryAccess: () => (
            key: owner,
            expiresAt: DateTime.now().add(const Duration(seconds: 45)),
          ),
        ),
      );
      await tester.enterText(_searchField, 'Deadpool');
      await tester.tap(find.text('Buscar carta'));
      await tester.pumpAndSettle();
      expect(find.byType(PriceHistorySection), findsNothing);
      await tester.tap(find.text('Consultar preço'));
      await tester.pumpAndSettle();
      expect(lookups, 0);
      expect(find.byType(PriceHistorySection), findsNothing);

      owner = ownerB;
      permit = true;
      scope.value = Object();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Consultar preço'));
      await tester.pumpAndSettle();
      expect(lookups, 1);
      final history = tester.widget<PriceHistorySection>(
        find.byType(PriceHistorySection),
      );
      expect(history.samples.map((p) => p.cents), containsAll([750, 1995]));
      expect(history.samples.map((p) => p.cents), isNot(contains(9900)));
      scope.value = Object();
      permit = false;
      await tester.pumpAndSettle();
      expect(find.byType(PriceHistorySection), findsNothing);

      owner = ownerWithInvalidHistory;
      permit = true;
      scope.value = Object();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Consultar preço'));
      await tester.pumpAndSettle();
      expect(lookups, 2);
      expect(find.text('Normal · R\$ 7,50'), findsOneWidget);
      expect(
        find.text('Preço consultado. Não foi possível salvar no histórico.'),
        findsOneWidget,
      );
      expect(
        (await SharedPreferences.getInstance()).getString(invalidKey),
        'histórico inválido',
      );
      expect(find.text('Ver na LigaMagic'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('in-flight quote cannot persist after account revocation', (
    tester,
  ) async {
    const owner =
        'cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc';
    final scope = ValueNotifier<Object>(Object());
    addTearDown(scope.dispose);
    var permit = true;
    final pending = Completer<Object?>();
    await tester.pumpWidget(
      _screen(
        get: (_, _) async => _cards('Deadpool'),
        lookup: (_) => pending.future,
        priceScope: scope,
        authorizePrices: () async => permit,
        priceHistoryAccess: () => permit
            ? (
                key: owner,
                expiresAt: DateTime.now().add(const Duration(seconds: 45)),
              )
            : null,
      ),
    );
    await tester.enterText(_searchField, 'Deadpool');
    await tester.tap(find.text('Buscar carta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Consultar preço'));
    await tester.pump();
    permit = false;
    scope.value = Object();
    pending.complete(_guide('Deadpool'));
    await tester.pumpAndSettle();
    expect(find.byType(PriceHistorySection), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(PriceHistory.keyFor(owner)), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'price failure closes cached pilot history until explicit retry',
    (tester) async {
      const owner =
          'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee';
      final scope = ValueNotifier<Object>(Object());
      addTearDown(scope.dispose);
      final pending = Completer<Object?>();
      await tester.pumpWidget(
        _screen(
          get: (_, _) async => _cards('Deadpool'),
          lookup: (_) => pending.future,
          priceScope: scope,
          authorizePrices: () async => true,
          priceHistoryAccess: () => (
            key: owner,
            expiresAt: DateTime.now().add(const Duration(seconds: 45)),
          ),
        ),
      );
      await tester.enterText(_searchField, 'Deadpool');
      await tester.tap(find.text('Buscar carta'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Consultar preço'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(PriceHistorySection), findsOneWidget);
      pending.completeError(StateError('Consulta indisponível.'));
      await tester.pumpAndSettle();
      expect(find.byType(PriceHistorySection), findsNothing);
      expect(find.text('Consultar preço'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('failure on B hides cached quote A and cancels pilot access', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const owner =
        'ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff';
    final scope = ValueNotifier<Object>(Object());
    addTearDown(scope.dispose);
    final scopeValue = scope.value;
    final expiry = DateTime.now().add(const Duration(seconds: 45));
    final calls = <String>[];
    final pending = Completer<Object?>();
    final first = jsonDecode(_cards('Deadpool').body) as Map;
    final second = jsonDecode(_cards('Sol Ring').body) as Map;
    final secondCard = (second['data'] as List).single as Map;
    secondCard['scryfall_uri'] = 'https://scryfall.com/card/lea/264/sol-ring';
    first['data'] = [...first['data'] as List, secondCard];
    await tester.pumpWidget(
      _screen(
        get: (_, _) async => http.Response(jsonEncode(first), 200),
        lookup: (card) async {
          final name = card['name']!;
          calls.add(name);
          if (name == 'Sol Ring') return pending.future;
          return _guide(name);
        },
        priceScope: scope,
        authorizePrices: () async => true,
        priceHistoryAccess: () => (key: owner, expiresAt: expiry),
      ),
    );
    await tester.enterText(_searchField, 'Deadpool');
    await tester.tap(find.text('Buscar carta'));
    await tester.pumpAndSettle();

    Finder consult(String name) => find.descendant(
      of: find.widgetWithText(Card, name),
      matching: find.text('Consultar preço'),
    );
    await tester.ensureVisible(consult('Deadpool'));
    await tester.tap(consult('Deadpool'));
    await tester.pumpAndSettle();
    expect(find.byType(CardsInlineGuide), findsOneWidget);
    expect(find.byType(PriceHistorySection), findsOneWidget);
    await tester.ensureVisible(consult('Sol Ring'));
    await tester.tap(consult('Sol Ring'));
    await tester.pump();
    pending.completeError(StateError('Consulta indisponível.'));
    await tester.pumpAndSettle();
    expect(find.byType(CardsInlineGuide), findsNothing);
    expect(find.byType(PriceHistorySection), findsNothing);
    expect(find.text('Consultar preço'), findsNWidgets(2));
    expect(scope.value, same(scopeValue));
    expect(calls, ['Deadpool', 'Sol Ring']);

    await tester.pump(const Duration(seconds: 46));
    await tester.pumpAndSettle();
    expect(find.byType(CardsInlineGuide), findsNothing);
    expect(find.byType(PriceHistorySection), findsNothing);
    expect(calls, ['Deadpool', 'Sol Ring']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pilot expiry removes history without another request', (
    tester,
  ) async {
    const owner =
        'dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd';
    final scope = ValueNotifier<Object>(Object());
    addTearDown(scope.dispose);
    final expiry = DateTime.now().add(const Duration(seconds: 10));
    var lookups = 0;
    await tester.pumpWidget(
      _screen(
        get: (_, _) async => _cards('Deadpool'),
        lookup: (_) async {
          lookups++;
          return _guide('Deadpool');
        },
        priceScope: scope,
        authorizePrices: () async => true,
        priceHistoryAccess: () => (key: owner, expiresAt: expiry),
      ),
    );
    await tester.enterText(_searchField, 'Deadpool');
    await tester.tap(find.text('Buscar carta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Consultar preço'));
    await tester.pumpAndSettle();
    expect(find.byType(PriceHistorySection), findsOneWidget);
    await tester.pump(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(lookups, 1);
    expect(find.byType(PriceHistorySection), findsNothing);
    expect(find.text('Consultar preço'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

final _searchField = find.byKey(const ValueKey('miaugic-cards-search'));

Widget _screen({
  required Future<http.Response> Function(Uri, Map<String, String>) get,
  required Future<Object?> Function(Map<String, String>) lookup,
  Future<bool> Function(Uri)? open,
  ValueNotifier<Object>? priceScope,
  Future<bool> Function()? authorizePrices,
  ({String key, DateTime expiresAt})? Function()? priceHistoryAccess,
}) {
  var clock = DateTime.utc(2026);
  return MaterialApp(
    home: Scaffold(
      body: MiaugicCardsPage(
        search: MesaArtSearch(
          get: get,
          now: () => clock = clock.add(const Duration(seconds: 1)),
        ),
        open: open ?? (_) async => true,
        ligaPrice: lookup,
        priceScope: priceScope == null ? null : () => priceScope,
        authorizePrices: authorizePrices,
        priceHistoryAccess: priceHistoryAccess,
        setSymbol: (code) => Icon(Icons.star, key: ValueKey(code)),
      ),
    ),
  );
}

http.Response _suggestions(String name) => http.Response(
  jsonEncode({
    'object': 'catalog',
    'data': [name],
  }),
  200,
);

http.Response _cards(
  String name, {
  String? oracle,
  String? type,
  String? printed,
}) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'object': 'list',
      'data': [
        {
          'name': name,
          'lang': printed == null ? 'en' : 'pt',
          if (printed != null) 'printed_name': printed,
          'oracle_id': oracle,
          'type_line': type,
          'set_name': 'Secret Lair Drop',
          'artist': 'Test artist',
          'scryfall_uri': 'https://scryfall.com/card/sld/1753/deadpool',
          'image_uris': {
            'art_crop':
                'https://cards.scryfall.io/art_crop/front/a/b/'
                'ab000000-0000-0000-0000-000000000001.jpg',
          },
        },
      ],
    }),
  ),
  200,
  headers: const {'content-type': 'application/json'},
);

Map<String, Object> _guide(String name) => {
  'schema': 3,
  'mode': 'cheapest_edition',
  'name': name,
  'currency': 'BRL',
  'stale': true,
  'observedAt': '2026-12-01T13:00:00Z',
  'prices': {
    'normal': {
      'priceCents': 750,
      'edition': {'code': 'ABC', 'number': '123', 'name': 'Fixture normal'},
    },
    'foil': {
      'priceCents': 1995,
      'edition': {'code': 'DEF', 'number': '23', 'name': 'Fixture foil'},
    },
  },
};
