/// Local match results, independent of the current table and its undo stack.
const mesaPlayerNameLimit = 40;

final _nameControls = RegExp(r'[\x00-\x1F\x7F\u202A-\u202E\u2066-\u2069]');
final _nameWhitespace = RegExp(r'\s+');
final _validResultId = RegExp(r'^[a-zA-Z0-9_.:-]{1,128}$');

/// Normalizes user-entered names without splitting UTF-16 surrogate pairs.
String? normalizeMesaPlayerName(String? name) {
  final clean = (name ?? '')
      .replaceAll(_nameControls, ' ')
      .replaceAll(_nameWhitespace, ' ')
      .trim();
  if (clean.isEmpty) return null;
  return String.fromCharCodes(clean.runes.take(mesaPlayerNameLimit))
      .trimRight();
}

String mesaPlayerDisplayName(String? name, int seat) =>
    normalizeMesaPlayerName(name) ?? 'Jogador ${seat + 1}';

class MesaMatchResult {
  MesaMatchResult({
    required this.id,
    required DateTime playedAt,
    required List<String?> playerNames,
    required this.winnerSeat,
  }) : playedAt = playedAt.toUtc(),
       playerNames = List.unmodifiable([
         for (final (seat, name) in playerNames.indexed)
           mesaPlayerDisplayName(name, seat),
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

  /// Zero-based. Null is an explicitly recorded draw.
  final int? winnerSeat;

  String? get winnerName {
    final winner = winnerSeat;
    return winner == null ? null : playerNames[winner];
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'playedAt': playedAt.toIso8601String(),
    'playerNames': playerNames,
    'winnerSeat': winnerSeat,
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
    if (playedAt == null ||
        names is! List ||
        names.length < 2 ||
        names.length > 6 ||
        names.any((name) => name != null && name is! String) ||
        (winner != null && winner is! int)) {
      return null;
    }
    try {
      return MesaMatchResult(
        id: raw['id'] as String,
        playedAt: playedAt,
        playerNames: names.cast<String?>(),
        winnerSeat: winner as int?,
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
