import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:miaugic/mesa_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _crop =
    'https://cards.scryfall.io/art_crop/front/8/2/824b2d73-2151-4e5e-9f05-8f63e2bdcaa9.jpg?1783909065';
const _source = 'https://scryfall.com/card/fdn/204/krenko-mob-boss';

http.Response _results() => http.Response(
  jsonEncode({
    'object': 'list',
    'data': [
      {
        'name': 'Krenko, Mob Boss',
        'printed_name': 'Krenko, Chefe da Turba',
        'lang': 'pt',
        'scryfall_uri': _source,
        'image_uris': {'art_crop': _crop},
        'artist': 'Lie Setiawan',
      },
      {
        'name': 'Jace',
        'scryfall_uri': 'https://scryfall.com/card/fin/1/jace',
        'card_faces': [
          {
            'name': 'Jace, Fixture',
            'artist': 'Artista de teste',
            'image_uris': {'art_crop': _crop.replaceFirst('/front/', '/back/')},
          },
        ],
      },
      {
        'name': 'Invalid',
        'scryfall_uri': _source,
        'image_uris': {
          'art_crop': _crop.replaceFirst('scryfall.io', 'example.org'),
        },
        'artist': 'Invalid',
      },
    ],
  }),
  200,
);

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await Scrollable.ensureVisible(tester.element(finder), alignment: .5);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _show(
  WidgetTester tester,
  MesaArtSearch search, {
  bool reduceMotion = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: child!,
      ),
      home: Scaffold(
        body: MiaugicMesaPage(
          onOpenRules: () {},
          fullTable: true,
          artSearch: search,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test(
    'Scryfall submission is scoped and cached; faces keep their credit',
    () async {
      var requests = 0;
      final search = MesaArtSearch(
        get: (uri, headers) async {
          requests++;
          expect(uri.host, 'api.scryfall.com');
          expect(uri.path, '/cards/search');
          expect(
            uri.queryParameters['q'],
            'name:"Krenko" (is:commander OR t:planeswalker) lang:any',
          );
          expect(headers['User-Agent'], contains('Miaugic'));
          expect(headers['Accept'], contains('application/json'));
          return _results();
        },
      );
      final a = await search.search(' Krenko ');
      final b = await search.search('krenko');
      expect(requests, 1);
      expect(a, b);
      expect(a.map((art) => art.name), [
        'Krenko, Chefe da Turba',
        'Jace, Fixture',
      ]);
      expect(a.last.artist, 'Artista de teste');
      expect(a.last.image.path, contains('/back/'));
    },
  );

  for (final example in [
    (name: "Tidus, Yuna's Guardian", slug: 'fic/5/tidus-yunas-guardian'),
    (name: 'Commander Mustard', slug: 'clu/6/commander-mustard'),
  ]) {
    test('finds crossover card ${example.name} by name', () async {
      final search = MesaArtSearch(
        get: (uri, _) async {
          expect(uri.queryParameters['q'], contains('name:"${example.name}"'));
          expect(uri.queryParameters['q'], isNot(contains('universesbeyond')));
          return http.Response(
            jsonEncode({
              'object': 'list',
              'data': [
                {
                  'name': example.name,
                  'scryfall_uri': 'https://scryfall.com/card/${example.slug}',
                  'image_uris': {'art_crop': _crop},
                  'artist': 'Artista de teste',
                },
              ],
            }),
            200,
          );
        },
      );

      final result = await search.search(example.name);
      expect(result.single.name, example.name);
    });
  }

  test(
    '429 blocks retries until cooldown, then allows an explicit retry',
    () async {
      var now = DateTime.utc(2026, 12, 19);
      var requests = 0;
      final search = MesaArtSearch(
        now: () => now,
        get: (_, _) async {
          return ++requests == 1
              ? http.Response('', 429, headers: {'retry-after': '90'})
              : _results();
        },
      );
      await expectLater(
        search.search('Krenko'),
        throwsA(isA<MesaArtSearchProblem>()),
      );
      now = now.add(const Duration(seconds: 61));
      await expectLater(
        search.search('Jace'),
        throwsA(isA<MesaArtSearchProblem>()),
      );
      expect(requests, 1);
      now = now.add(const Duration(seconds: 30));
      expect(await search.search('Jace'), hasLength(2));
      expect(requests, 2);
    },
  );

  testWidgets('the life card follows the pointer over four commands', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _show(tester, MesaArtSearch(get: (_, _) async => _results()));

    final seat = find.byKey(const ValueKey('seat-orientation-4'));
    final panel = find.byKey(const ValueKey('mesa-seat-background-4'));
    final life = find.byKey(const ValueKey('player-life-4'));
    final center = tester.getCenter(seat);
    final originalLife = tester.getCenter(life).dy;
    expect(panel, findsNothing);

    final canceled = await tester.startGesture(center);
    await canceled.moveBy(const Offset(0, -30));
    await tester.pump();
    expect(panel, findsOneWidget);
    final position = tester.getCenter(life).dy;
    expect(position, lessThan(originalLife));
    await canceled.moveBy(const Offset(0, -36));
    await tester.pump();
    expect(tester.getCenter(life).dy, closeTo(position - 36, 1));
    await canceled.cancel();
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(tester.getCenter(life).dy, closeTo(originalLife, 1));
    expect(tester.widget<Text>(life).data, '40');

    await tester.drag(seat, const Offset(0, -65));
    await tester.pumpAndSettle();
    for (final action in ['profile', 'background', 'eliminate', 'partner']) {
      expect(
        find.byKey(ValueKey('mesa-seat-$action-4')).hitTestable(),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('mesa-seat-$action-1')), findsNothing);
    }

    await tester.drag(seat, const Offset(0, -65));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    await tester.drag(seat, const Offset(0, 65));
    await tester.pumpAndSettle();
    expect(panel.hitTestable(), findsOneWidget);
    await tester.drag(seat, const Offset(0, -65));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    await tester.tap(find.byKey(const ValueKey('player-plus-4')));
    await tester.pump();
    expect(tester.widget<Text>(life).data, '41');
  });

  testWidgets('the four-command panel honors reduced motion', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _show(
      tester,
      MesaArtSearch(get: (_, _) async => _results()),
      reduceMotion: true,
    );
    final seat = find.byKey(const ValueKey('seat-orientation-4'));
    final panel = find.byKey(const ValueKey('mesa-seat-background-4'));
    await tester.drag(seat, const Offset(0, -65));
    await tester.pump();
    expect(panel.hitTestable(), findsOneWidget);
    await tester.drag(seat, const Offset(0, -65));
    await tester.pump();
    expect(panel, findsNothing);
  });

  testWidgets('eliminate is explicit and undoable', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _show(tester, MesaArtSearch(get: (_, _) async => _results()));
    final seat = find.byKey(const ValueKey('seat-orientation-4'));
    final eliminate = find.byKey(const ValueKey('mesa-seat-eliminate-4'));
    await tester.drag(seat, const Offset(0, -65));
    await tester.pumpAndSettle();
    await _tap(tester, eliminate);
    expect(find.text('Eliminar Jogador 4?'), findsOneWidget);
    await _tap(tester, find.widgetWithText(FilledButton, 'Eliminar'));
    final prefs = await SharedPreferences.getInstance();
    final state = jsonDecode(prefs.getString('miaugic.mesao.v1')!) as Map;
    expect(state['table']['players'][3]['life'], 0);
    await _tap(tester, find.byTooltip('Opções da mesa'));
    await _tap(tester, find.text('Desfazer'));
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('player-life-4'))).data,
      '40',
    );
  });

  testWidgets('profile and partner commands are usable directly', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await _show(tester, MesaArtSearch(get: (_, _) async => _results()));
    final seat = find.byKey(const ValueKey('seat-orientation-4'));
    await tester.drag(seat, const Offset(0, -65));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('mesa-seat-profile-4')));
    await _tap(tester, find.text('Salvar perfil atual'));
    final prefs = await SharedPreferences.getInstance();
    final profiles =
        jsonDecode(prefs.getString('miaugic.mesao.perfis.v1')!) as List;
    expect(profiles.single['name'], 'Jogador 4');

    await tester.drag(seat, const Offset(0, -65));
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('mesa-seat-partner-4')));
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Parceiro'))
          .selected,
      true,
    );
    // Merely opening the picker must not toggle the partner on the live table.
    final state = prefs.getString('miaugic.mesao.v1');
    expect(
      state == null || (jsonDecode(state) as Map)['partnerSeats'].isEmpty,
      true,
    );
  });

  testWidgets(
    'seat-relative swipe toggles Fundo; second art is local to the seat',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 600);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var requests = 0;
      final search = MesaArtSearch(
        get: (_, _) async {
          requests++;
          return _results();
        },
      );
      await _show(tester, search);
      Finder seat(int seat) => find.byKey(ValueKey('seat-orientation-$seat'));
      Finder tool(int seat) =>
          find.byKey(ValueKey('mesa-seat-background-$seat'));
      Future<void> swipe(int seatNo, double dy) async {
        await tester.drag(seat(seatNo), Offset(0, dy));
        await tester.pumpAndSettle();
      }

      await swipe(4, -60);
      expect(tool(4), findsOneWidget);
      expect(tool(1), findsNothing);
      await swipe(4, -60);
      expect(tool(4), findsNothing);
      await swipe(1, 60);
      expect(tool(1), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('player-life-1'))).data,
        '40',
      );

      await _tap(tester, tool(1));
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Jogador 1'))
            .selected,
        true,
      );
      await tester.enterText(
        find.byKey(const ValueKey('mesa-art-query')),
        'Krenko',
      );
      await tester.pumpAndSettle();
      expect(requests, 0);
      await _tap(tester, find.text('Buscar carta'));
      await _tap(tester, find.text('Krenko, Chefe da Turba').last);
      await _tap(tester, find.byType(SwitchListTile));
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Parceiro'));
      await _tap(tester, find.text('Jace, Fixture').last);
      expect(requests, 1);
      final prefs = await SharedPreferences.getInstance();
      final data = jsonDecode(prefs.getString('miaugic.mesao.v1')!) as Map;
      expect(data['seatArt'].keys, ['0']);
      expect(data['seatArt']['0']['name'], 'Krenko, Chefe da Turba');
      expect(data['partnerArt']['0']['name'], 'Jace, Fixture');
      expect(data['partnerSeats'], [0]);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await _show(tester, search);
      await _tap(
        tester,
        find.byTooltip('Dano de comandante recebido pelo jogador 4'),
      );
      await _tap(
        tester,
        find.byTooltip('Aumentar dano de comandante · Do jogador 1'),
      );
      await _tap(
        tester,
        find.byTooltip('Aumentar dano de comandante · Parceiro do jogador 1'),
      );
      expect(find.text('Vida: 38'), findsOneWidget);
      Navigator.of(tester.element(find.text('Vida: 38'))).pop();
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Opções da mesa'));
      await _tap(tester, find.text('Histórico da mesa'));
      expect(
        find.textContaining('Jogador 4 · Comandante do jogador 1'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Jogador 4 · Parceiro do jogador 1'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
