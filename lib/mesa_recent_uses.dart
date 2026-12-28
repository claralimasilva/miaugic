import 'mesa_results.dart';
import 'mesa_seat_profiles.dart';

typedef MesaDeckChoice = ({String id, String label});

String? mesaNameKey(String? name) =>
    normalizeMesaPlayerName(name)?.toLowerCase();

bool _anonymous(String? name) =>
    name == null || RegExp(r'^jogador [1-6]$').hasMatch(name);

List<String> mesaRecentNames(Iterable<MesaMatchResult> results) {
  final seen = <String>{};
  return [
    for (final result in results)
      for (final name in result.playerNames)
        if (!_anonymous(mesaNameKey(name)) && seen.add(mesaNameKey(name)!))
          name,
  ];
}

class MesaRecentUse {
  const MesaRecentUse({
    required this.matchId,
    required this.seat,
    required this.profile,
    this.deck,
  });

  final String matchId;
  final int seat;
  final MesaSeatProfile profile;
  final MesaDeckChoice? deck;

  Map<String, Object?> toJson() => {
    'matchId': matchId,
    'seat': seat,
    'profile': profile.toJson(),
    if (deck case final choice?)
      'deck': {'id': choice.id, 'label': choice.label},
  };

  static MesaRecentUse? fromJson(Object? raw) {
    if (raw is! Map ||
        raw['matchId'] is! String ||
        raw['seat'] is! int ||
        (raw['seat'] as int) < 0 ||
        (raw['seat'] as int) >= 6) {
      return null;
    }
    final profile = MesaSeatProfile.fromJson(raw['profile']);
    if (profile == null) return null;
    final choice = raw['deck'];
    return MesaRecentUse(
      matchId: raw['matchId'] as String,
      seat: raw['seat'] as int,
      profile: profile,
      deck: choice is Map && choice['id'] is String && choice['label'] is String
          ? (id: choice['id'] as String, label: choice['label'] as String)
          : null,
    );
  }
}

/// Names identify suggestions, not a guaranteed identity. A duplicate in the
/// current roster or recorded match blocks suggestions from that match.
List<({String label, MesaRecentUse? use})> mesaRecentUses(
  String? name,
  Iterable<String?> roster,
  Iterable<MesaMatchResult> results,
  Iterable<MesaRecentUse> snapshots,
) {
  final key = mesaNameKey(name);
  if (_anonymous(key) ||
      roster.where((item) => mesaNameKey(item) == key).length != 1) {
    return [];
  }
  final seen = <String>{};
  final choices = <({String label, MesaRecentUse? use})>[];
  for (final result in results) {
    final matches = result.playerNames.indexed
        .where((item) => mesaNameKey(item.$2) == key)
        .toList();
    if (matches.length != 1) continue;
    final seat = matches.single.$1;
    final snapshot = snapshots
        .where(
          (item) =>
              item.matchId == result.id &&
              item.seat == seat &&
              mesaNameKey(item.profile.name) == key,
        )
        .firstOrNull;
    final commander = result.playerDecks[seat];
    final label = [
      if ((snapshot?.deck ?? result.playerDeckChoices[seat]) case final deck?)
        deck.label,
      if (commander != null) commander,
    ].join(' · ');
    if (label.isNotEmpty && seen.add(label.toLowerCase())) {
      choices.add((label: label, use: snapshot));
    }
    if (choices.length >= 5) break;
  }
  return choices;
}
