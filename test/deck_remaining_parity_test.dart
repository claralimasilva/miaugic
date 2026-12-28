import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:miaugic/card_functional_roles.dart';
import 'package:miaugic/deck_external_links.dart';
import 'package:miaugic/deck_library.dart';
import 'package:miaugic/deck_role_guide.dart';
import 'package:miaugic/deck_undo_snapshot.dart';
import 'package:miaugic/decks_page.dart';
import 'package:miaugic/mesa_card_art.dart';
import 'package:shared_preferences/shared_preferences.dart';

MesaCardArt _card(
  String name,
  int id, {
  String? canonical,
  int? printing,
}) => MesaCardArt.fromJson({
  'name': name,
  if (canonical != null) 'catalogName': canonical,
  'artist': 'Synthetic artist',
  'typeLine': 'Creature — Cat',
  'oracleId': 'ab000000-0000-0000-0000-00000000000$id',
  'image':
      'https://cards.scryfall.io/art_crop/front/a/b/ab000000-0000-0000-0000-00000000000${printing ?? id}.jpg',
  'source': 'https://scryfall.com/card/abc/${printing ?? id}/carta-$id',
})!;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('EDHREC list includes only canonical names and main copies', () {
    final commander = DeckCard(newDeckId(), _card('Leader', 1), 1);
    final partner = DeckCard(newDeckId(), _card('Partner', 2), 1);
    final main = DeckCard(
      newDeckId(),
      _card('Anel Solar', 3, canonical: 'Sol Ring'),
      3,
      owned: 1,
      note: 'Private note',
    );
    final reserve = DeckCard(newDeckId(), _card('Reserve', 4), 1);
    final considering = DeckCard(newDeckId(), _card('Maybe', 5), 1);
    final deck = LocalDeck(
      id: newDeckId(),
      name: 'Local',
      cards: [commander, partner, main],
      commanderRowId: commander.id,
      partnerRowId: partner.id,
      sideboard: [reserve],
      considering: [considering],
    );
    expect(edhrecActiveDeckText(deck), '3 Sol Ring');
    expect(edhrecRecsUrl.toString(), 'https://edhrec.com/recs');
  });

  test(
    'addition undo restores complete prior snapshot and rejects stale objects',
    () {
      final commander = DeckCard(newDeckId(), _card('Leader', 1), 1);
      final original = DeckCard(
        newDeckId(),
        _card('Original', 2),
        2,
        alternateArt: _card('Original', 2, printing: 7),
        owned: 1,
        note: 'Comment',
        manualRoles: const [],
      );
      final before = LocalDeck(
        id: newDeckId(),
        name: 'Keep',
        commanderRowId: commander.id,
        cards: [commander, original],
        sideboard: [DeckCard(newDeckId(), _card('Reserve', 3), 1)],
        considering: [DeckCard(newDeckId(), _card('Maybe', 4), 1)],
      );
      final after = before
          .changeCard(original.card, -1)
          .changeCard(original.card, -1)
          .changeCard(_card('New', 5), 1);
      final undo = DeckUndoSnapshot(before, after);
      expect(undo.matches(after), isTrue);
      final restored = undo.restore(after);
      expect(restored.toJson(), {
        ...before.toJson(),
        'revision': after.revision + 1,
      });
      expect(undo.matches(restored), isFalse);
      expect(undo.matches(after.changeCard(_card('Another', 6), 1)), isFalse);
      expect(() => undo.restore(restored), throwsFormatException);
    },
  );

  test('every displayed function has a local explanation', () {
    expect(deckRoleRuleDescriptions.keys.toSet(), cardDisplayRoleKeys.toSet());
    expect(
      deckRoleRuleDescriptions.values.every((value) => value.isNotEmpty),
      isTrue,
    );
  });

  testWidgets('standalone art opens temporary comparison without saving art', (
    tester,
  ) async {
    final original = _card('Alpha', 1);
    final alternate = _card('Alpha', 1, printing: 2);
    var requests = 0;
    final search = MesaArtSearch(
      get: (uri, _) async {
        requests++;
        expect(uri.queryParameters['unique'], 'prints');
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'object': 'list',
              'data': [
                {
                  'name': alternate.name,
                  'artist': alternate.artist,
                  'lang': 'en',
                  'type_line': alternate.typeLine,
                  'oracle_id': alternate.oracleId,
                  'scryfall_uri': alternate.source.toString(),
                  'image_uris': {'art_crop': alternate.image.toString()},
                },
              ],
            }),
          ),
          200,
        );
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => showStandaloneCardArt(
                context,
                card: original,
                catalog: search,
                previewBuilder: (art) =>
                    Text('Preview ${art.source.pathSegments[2]}'),
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await tester.pumpAndSettle();
    expect(
      find.text('Visualização temporária. Nenhuma carta nem preço é alterado.'),
      findsOneWidget,
    );
    expect(find.text('Usar arte'), findsNothing);
    expect(requests, 1);
    await tester.tap(find.byTooltip('Próxima arte'));
    await tester.pumpAndSettle();
    final compare = find.text('Comparar com a arte original');
    await tester.ensureVisible(compare);
    await tester.tap(compare);
    await tester.pumpAndSettle();
    expect(find.text('Comparar artes'), findsOneWidget);
    expect(find.text('Usar arte'), findsNothing);
    expect(find.text('Arte candidata'), findsOneWidget);
    await tester.tap(find.text('Voltar'));
    await tester.pumpAndSettle();
    expect(find.text('Outras artes'), findsOneWidget);
    await tester.tap(find.text('Fechar'));
    await tester.pumpAndSettle();
    expect(await DeckLibrary.load(), isEmpty);
    expect(requests, 1);
  });
}
