import 'dart:math' as math;

/// Each round rolls only the seats still tied for the highest result.
/// Seat IDs are logical, not their current visual positions.
class MesaOpeningDraw {
  MesaOpeningDraw(int seats, math.Random random) {
    if (seats < 2) {
      throw ArgumentError.value(seats, 'seats', 'Expected at least 2 seats');
    }
    var eligible = List.generate(seats, (seat) => seat);
    while (eligible.length > 1) {
      final scores = {
        for (final seat in eligible) seat: random.nextInt(20) + 1,
      };
      rounds.add(Map.unmodifiable(scores));
      final high = scores.values.reduce(math.max);
      eligible = [
        for (final seat in eligible)
          if (scores[seat] == high) seat,
      ];
    }
    winner = eligible.single;
  }

  final rounds = <Map<int, int>>[];
  late final int winner;
}
