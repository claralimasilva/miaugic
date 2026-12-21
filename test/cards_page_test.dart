import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, kIsWeb;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/cards_page.dart';
import 'package:miaugic/main.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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
      ['Cartas', 'Mesão', 'Regras'],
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
    expect(find.text('Magic 2010 · M10 · nº 146'), findsOneWidget);

    await tester.tap(find.text('Ver na LigaMagic'));
    await tester.pumpAndSettle();
    expect(find.text('Preço indisponível no app.'), findsOneWidget);
    expect(find.text('Consultar preço'), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Ver na LigaMagic'),
      ),
    );
    await tester.pumpAndSettle();
    expect(links.single.host, 'www.ligamagic.com.br');
    expect(links.single.queryParameters['card'], 'Lightning Bolt');
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();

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
  testWidgets('Cartas tag requests the winning finish and uses its symbol', (
    tester,
  ) async {
    final queries = <Map<String, String>>[];
    final requestedSets = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiaugicCardsPage(
            search: MesaArtSearch(
              get: (_, _) async => http.Response(
                jsonEncode({
                  'object': 'list',
                  'data': [
                    {
                      'name': 'Lightning Bolt',
                      'printed_name': 'Raio',
                      'lang': 'pt',
                      'set_name': 'Magic 2010',
                      'artist': 'Test artist',
                      'scryfall_uri':
                          'https://scryfall.com/card/m10/146/pt/raio',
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
            ),
            open: (_) async => true,
            ligaPrice: (card) async {
              queries.add(card);
              return {
                'schema': 2,
                'mode': 'cheapest_edition',
                'name': 'Lightning Bolt',
                'finish': 'foil',
                'currency': 'BRL',
                'priceCents': 750,
                'observedAt': '2026-12-01T13:00:00Z',
                'edition': {'code': 'ABC', 'number': '123', 'name': 'Fixture'},
              };
            },
            setSymbol: (code) {
              requestedSets.add(code);
              return Icon(Icons.star, key: ValueKey(code));
            },
          ),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('miaugic-cards-search')),
      'Raio',
    );
    await tester.tap(find.text('Buscar carta'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.local_offer_outlined));
    await tester.pumpAndSettle();
    expect(queries, isEmpty);
    expect(requestedSets, isEmpty);
    await tester.tap(find.text('Foil'));
    await tester.tap(find.text('Consultar preço'));
    await tester.pumpAndSettle();
    expect(queries.single, {
      'mode': 'cheapest_edition',
      'name': 'Lightning Bolt',
      'finish': 'foil',
    });
    expect(requestedSets, isNotEmpty);
    expect(requestedSets.toSet(), {'ABC'});
    expect(find.byKey(const ValueKey('ABC')), findsOneWidget);
    expect(find.text('R\$ 7,50'), findsOneWidget);
    expect(find.text('Fixture'), findsNothing);
  });
}
