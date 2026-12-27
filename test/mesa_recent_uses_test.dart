import 'package:flutter_test/flutter_test.dart';
import 'package:miaugic/mesa_recent_uses.dart';
import 'package:miaugic/mesa_results.dart';
import 'package:miaugic/mesa_seat_profiles.dart';

MesaMatchResult game(String id, List<String?> names, List<String?> decks) =>
    MesaMatchResult(
      id: id,
      playedAt: DateTime.utc(2026),
      playerNames: names,
      winnerSeat: 0,
      playerDecks: decks,
    );

void main() {
  test(
    'history suggestions normalize names without merging duplicate seats',
    () {
      final old = game('old', ['  Ana  Maria ', null], ['Commander A', null]);
      final duplicate = game(
        'duplicate',
        ['Ana Maria', 'ANA MARIA'],
        ['Commander X', 'Commander Y'],
      );
      expect(mesaRecentNames([old, duplicate]), ['Ana Maria']);
      expect(
        mesaRecentUses('ana maria', ['Ana Maria', 'ANA MARIA'], [old], []),
        isEmpty,
      );
      final uses = mesaRecentUses(
        'ANA  MARIA',
        ['Ana Maria', 'Pedro'],
        [duplicate, old],
        [],
      );
      expect(uses.single.label, 'Commander A');
      expect(uses.single.use, isNull);
    },
  );

  test(
    'explicit recorded deck identity persists without inventing old decks',
    () {
      final match = game('recorded', ['Ana', 'Pedro'], ['Commander A', null]);
      const snapshot = MesaRecentUse(
        matchId: 'recorded',
        seat: 0,
        profile: MesaSeatProfile(
          name: 'Ana',
          art: null,
          partnerArt: null,
          hasPartner: false,
        ),
        deck: (id: 'saved-deck', label: 'Meu deck'),
      );
      final restored = MesaRecentUse.fromJson(snapshot.toJson())!;
      final uses = mesaRecentUses('ana', ['Ana', 'Pedro'], [match], [restored]);
      expect(uses.single.label, 'Meu deck · Commander A');
      expect(uses.single.use?.deck?.id, 'saved-deck');
      expect(mesaRecentUses('Ana', ['Ana', 'Pedro'], [], [restored]), isEmpty);
    },
  );
}
