import 'dart:convert';

import 'mesa_history.dart';

const _reportMoveBytes = 3500;

/// Stores only known rankings. An early finish never ranks the living seats.
List<int?> mesaSessionPlaces({
  required int seats,
  required List<int> eliminated,
  required int? winnerSeat,
}) {
  final places = List<int?>.filled(seats, null);
  var place = seats;
  for (final seat in eliminated) {
    if (seat < 0 ||
        seat >= seats ||
        seat == winnerSeat ||
        places[seat] != null ||
        place <= 1) {
      continue;
    }
    places[seat] = place--;
  }
  if (winnerSeat != null && winnerSeat >= 0 && winnerSeat < seats) {
    places[winnerSeat] = 1;
  }
  return places;
}

/// Keep the order in which seats actually went to zero. A revival (including
/// undo) removes that elimination so it cannot count toward the final report.
void updateMesaSessionEliminations(
  List<int> eliminated,
  List<int> before,
  List<int> after,
) {
  for (var seat = 0; seat < before.length && seat < after.length; seat++) {
    if (before[seat] > 0 && after[seat] <= 0 && !eliminated.contains(seat)) {
      eliminated.add(seat);
    } else if (before[seat] <= 0 && after[seat] > 0) {
      eliminated.remove(seat);
    }
  }
}

class MesaSessionReport {
  MesaSessionReport._({
    required this.startedAt,
    required this.endedAt,
    required List<int?> places,
    required List<MesaHistoryEntry> moves,
    required this.historyTruncated,
    required this.endedEarly,
  }) : places = List.unmodifiable(places),
       moves = List.unmodifiable(moves);

  factory MesaSessionReport.capture({
    required DateTime startedAt,
    required DateTime endedAt,
    required List<int?> places,
    required List<MesaHistoryEntry> newestFirst,
    required bool historyTruncated,
    required bool endedEarly,
  }) {
    final moves = <MesaHistoryEntry>[];
    var bytes = 0;
    for (final move in newestFirst) {
      bytes += utf8.encode(jsonEncode(move.toJson())).length + 1;
      if (bytes > _reportMoveBytes) break;
      moves.add(move);
    }
    return MesaSessionReport._(
      startedAt: startedAt.toUtc(),
      endedAt: endedAt.isBefore(startedAt)
          ? startedAt.toUtc()
          : endedAt.toUtc(),
      places: places,
      moves: moves,
      historyTruncated: historyTruncated || moves.length < newestFirst.length,
      endedEarly: endedEarly,
    );
  }

  final DateTime startedAt;
  final DateTime endedAt;
  final List<int?> places;
  final List<MesaHistoryEntry> moves;
  final bool historyTruncated;
  final bool endedEarly;

  Duration get duration => endedAt.difference(startedAt);

  Map<String, Object> toJson() => {
    'startedAt': startedAt.toIso8601String(),
    'endedAt': endedAt.toIso8601String(),
    'places': places,
    'moves': [for (final move in moves) move.toJson()],
    if (historyTruncated) 'historyTruncated': true,
    if (endedEarly) 'endedEarly': true,
  };

  static MesaSessionReport? tryFromJson(
    Object? raw, {
    required int seats,
    required int? winnerSeat,
  }) {
    if (raw is! Map) return null;
    final start = raw['startedAt'];
    final end = raw['endedAt'];
    final places = raw['places'];
    final moves = raw['moves'];
    final started = start is String ? DateTime.tryParse(start) : null;
    final ended = end is String ? DateTime.tryParse(end) : null;
    if (started == null ||
        ended == null ||
        ended.isBefore(started) ||
        places is! List ||
        places.length != seats ||
        moves is! List ||
        moves.length > MesaHistory.limit ||
        places.any((p) => p != null && (p is! int || p < 1 || p > seats))) {
      return null;
    }
    final ranks = places.whereType<int>().toList();
    if (ranks.length != ranks.toSet().length ||
        places.indexOf(1) != (winnerSeat ?? -1) ||
        (raw['endedEarly'] == true && winnerSeat != null)) {
      return null;
    }
    try {
      return MesaSessionReport.capture(
        startedAt: started,
        endedAt: ended,
        places: places.cast<int?>(),
        newestFirst: moves.map(MesaHistoryEntry.fromJson).toList(),
        historyTruncated: raw['historyTruncated'] == true,
        endedEarly: raw['endedEarly'] == true,
      );
    } on Object {
      return null;
    }
  }
}
