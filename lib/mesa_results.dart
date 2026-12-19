import 'mesa_session_record.dart';

/// Local match results, independent of the current table and its undo stack.
const mesaPlayerNameLimit = 40;
const mesaDeckNameLimit = 180;

final _nameControls = RegExp(r'[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]');
final _nameWhitespace = RegExp(r'\s+');
final _validResultId = RegExp(r'^[a-zA-Z0-9_.:-]{1,128}$');

/// Normalizes user-entered names without splitting UTF-16 surrogate pairs.
String? normalizeMesaPlayerName(String? name) =>
    _normalizeMesaLabel(name, mesaPlayerNameLimit);

String? normalizeMesaDeckName(String? name) =>
    _normalizeMesaLabel(name, mesaDeckNameLimit);

String? _normalizeMesaLabel(String? name, int limit) {
  final clean = (name ?? '')
      .replaceAll(_nameControls, ' ')
      .replaceAll(_nameWhitespace, ' ')
      .trim();
  if (clean.isEmpty) return null;
  return String.fromCharCodes(clean.runes.take(limit)).trimRight();
}

String mesaPlayerDisplayName(String? name, int seat) =>
    normalizeMesaPlayerName(name) ?? 'Jogador ${seat + 1}';

class MesaMatchResult {
  MesaMatchResult({
    required this.id,
    required DateTime playedAt,
    required List<String?> playerNames,
    required this.winnerSeat,
    List<String?>? playerDecks,
    this.session,
  }) : playedAt = playedAt.toUtc(),
       playerNames = List.unmodifiable([
         for (final (seat, name) in playerNames.indexed)
           mesaPlayerDisplayName(name, seat),
       ]),
       playerDecks = List.unmodifiable([
         for (var seat = 0; seat < playerNames.length; seat++)
           normalizeMesaDeckName(
             playerDecks != null && seat < playerDecks.length
                 ? playerDecks[seat]
                 : null,
           ),
       ]) {
    if (!_validResultId.hasMatch(id)) {
      throw ArgumentError.value(id, 'id', 'Invalid match ID');
    }
    if (playerNames.length < 2 || playerNames.length > 6) {
      throw ArgumentError.value(
        playerNames.length,
        'playerNames',
        'Expected 2–6 players',
      );
    }
    final winner = winnerSeat;
    if (winner != null && (winner < 0 || winner >= playerNames.length)) {
      throw ArgumentError.value(
        winner,
        'winnerSeat',
        'Winner must be a participant',
      );
    }
  }

  final String id;

  /// Stored in UTC; call [DateTime.toLocal] at the presentation boundary.
  final DateTime playedAt;

  /// Immutable names as they appeared when this match was saved.
  final List<String> playerNames;

  /// Immutable commander labels, aligned with the participant seats.
  final List<String?> playerDecks;

  /// Zero-based. Null is an explicitly recorded draw.
  final int? winnerSeat;

  final MesaSessionReport? session;

  String? get winnerName {
    final winner = winnerSeat;
    return winner == null ? null : playerNames[winner];
  }

  String? get winnerDeck {
    final winner = winnerSeat;
    return winner == null ? null : playerDecks[winner];
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'playedAt': playedAt.toIso8601String(),
    'playerNames': playerNames,
    if (playerDecks.any((deck) => deck != null)) 'playerDecks': playerDecks,
    'winnerSeat': winnerSeat,
    if (session case final report?) 'session': report.toJson(),
  };

  static MesaMatchResult? tryFromJson(Object? raw) {
    if (raw is! Map ||
        raw['id'] is! String ||
        raw['playedAt'] is! String ||
        !raw.containsKey('winnerSeat')) {
      return null;
    }
    final playedAt = DateTime.tryParse(raw['playedAt'] as String);
    final names = raw['playerNames'];
    final winner = raw['winnerSeat'];
    final decks = raw['playerDecks'];
    if (playedAt == null ||
        names is! List ||
        names.length < 2 ||
        names.length > 6 ||
        names.any((name) => name != null && name is! String) ||
        (winner != null && winner is! int)) {
      return null;
    }
    final winnerIndex = winner is int ? winner : null;
    try {
      return MesaMatchResult(
        id: raw['id'] as String,
        playedAt: playedAt,
        playerNames: names.cast<String?>(),
        winnerSeat: winnerIndex,
        session: MesaSessionReport.tryFromJson(
          raw['session'],
          seats: names.length,
          winnerSeat: winnerIndex,
        ),
        // Optional malformed deck entries do not discard a valid winner/date.
        playerDecks: decks is List
            ? [
                for (final deck in decks.take(names.length))
                  deck is String ? deck : null,
              ]
            : null,
      );
    } on ArgumentError {
      return null;
    }
  }
}

/// At most 200 finished games. Newer games come first and repeated IDs do not
/// replace an existing game (including when the save button is tapped twice).
class MesaMatchResults {
  static const int limit = 200;
  final _items = <MesaMatchResult>[];
  final _ids = <String>{};

  List<MesaMatchResult> get newestFirst => List.unmodifiable(_items);

  bool record(MesaMatchResult result) {
    if (!_ids.add(result.id)) return false;
    _items.add(result);
    _sortAndTrim();
    return _ids.contains(result.id);
  }

  /// Deletes only this saved result. Whether the live table already finished
  /// is tracked separately by the caller and is not affected by this action.
  bool remove(String id) {
    if (!_ids.remove(id)) return false;
    _items.removeWhere((result) => result.id == id);
    return true;
  }

  /// Restores a single list, keeping useful rows when others are malformed.
  void restore(Object? raw) {
    _items.clear();
    _ids.clear();
    if (raw is! List) return;
    for (final row in raw) {
      final result = MesaMatchResult.tryFromJson(row);
      if (result != null && _ids.add(result.id)) _items.add(result);
    }
    _sortAndTrim();
  }

  List<Map<String, Object?>> toJson() => [
    for (final result in _items) result.toJson(),
  ];

  void _sortAndTrim() {
    _items.sort((a, b) {
      final chronological = b.playedAt.compareTo(a.playedAt);
      return chronological == 0 ? b.id.compareTo(a.id) : chronological;
    });
    if (_items.length <= limit) return;
    for (final removed in _items.skip(limit)) {
      _ids.remove(removed.id);
    }
    _items.removeRange(limit, _items.length);
  }
}
