import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/card_functional_roles.dart';

Map<String, dynamic> c(String text, [String type = 'Sorcery']) => {
  'oracle_text': text,
  'type_line': type,
};

void main() {
  test('ramp, compra, counter, remoção e tutor', () {
    expect(autoCardRoles(c('{T}: Add {C}{C}.', 'Artifact')), contains('ramp'));
    expect(autoCardRoles(c('Draw three cards.')), contains('draw'));
    expect(
      autoCardRoles(c('Counter target spell.', 'Instant')),
      contains('counter'),
    );
    expect(autoCardRoles(c('Destroy target creature.', 'Instant')), [
      'removal',
    ]);
    expect(
      autoCardRoles(
        c('Search your library for a card, put it into your hand.'),
      ),
      ['tutor'],
    );
  });

  test('Blasphemous Act é limpeza de mesa, não redução de custo', () {
    final r = autoCardRoles(
      c(
        'This spell costs {1} less to cast for each creature on the battlefield.\nBlasphemous Act deals 13 damage to each creature.',
      ),
    );
    expect(r, contains('wipe'));
    expect(r, isNot(contains('cost')));
  });

  test('redução de custo para outras mágicas conta', () {
    expect(
      autoCardRoles(
        c('Creature spells you cast cost {1} less to cast.', 'Enchantment'),
      ),
      ['cost'],
    );
  });

  test('terreno e dados ausentes não têm função; faces são lidas', () {
    expect(autoCardRoles(c('{T}: Add {G}.', 'Basic Land — Forest')), isEmpty);
    expect(autoCardRoles(null), isEmpty);
    expect(
      autoCardRoles({
        'type_line': 'Creature',
        'card_faces': [
          {'oracle_text': 'Draw a card.'},
          {'oracle_text': ''},
        ],
      }),
      ['draw'],
    );
  });

  test('manual vence automático, inclusive lista vazia', () {
    final card = c('Counter target spell.', 'Instant');
    expect(assignedCardRoles(['stax', 'x', 'stax'], card), ['stax']);
    expect(assignedCardRoles(<String>[], card), isEmpty);
    expect(assignedCardRoles(null, card), ['counter']);
  });
}
