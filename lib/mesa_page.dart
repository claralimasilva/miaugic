import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart'
    show ValueListenable, defaultTargetPlatform, kIsWeb;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'deck_library.dart';
import 'mesa_card_art.dart';
import 'mesa_commander_sources.dart';
import 'mesa_dice.dart';
import 'mesa_opening.dart';
import 'mesa_groups.dart';
import 'mesa_history.dart';
import 'mesa_zero_life.dart';
import 'mesa_layout.dart';
import 'mesa_results.dart';
import 'mesa_recent_uses.dart';
import 'mesa_results_backup.dart';
import 'mesa_seat_profiles.dart';
import 'mesa_session.dart';
import 'mesa_session_record.dart';
import 'victory_cloud_dialog.dart';

const _storeKey = 'miaugic.mesao.v1';
const _maxHistory = 40;
const _backupChannel = MethodChannel('com.clara.miaugic/results_backup');

bool get _supportsResultsBackup =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

enum _SeatDetails { all, poison, commander }

enum _TableAction {
  undo,
  settings,
  history,
  art,
  results,
  names,
  session,
  groups,
  dice,
  normalScreen,
  fullScreen,
}

class MiaugicMesaPage extends StatefulWidget {
  const MiaugicMesaPage({
    super.key,
    required this.onOpenRules,
    this.fullTable = false,
    this.resultsInParent = false,
    this.artSearch,
    this.openingRandom,
    this.onEnterFullTable,
    this.onExitFullTable,
  });

  final VoidCallback onOpenRules;
  final bool fullTable;
  final bool resultsInParent;
  final MesaArtSearch? artSearch;
  final math.Random? openingRandom;
  final VoidCallback? onEnterFullTable;
  final VoidCallback? onExitFullTable;

  @override
  State<MiaugicMesaPage> createState() => MiaugicMesaPageState();
}

class _Player {
  const _Player(this.life, {this.poison = 0, this.damage = const {}});

  factory _Player.fromJson(Object? raw) {
    final data = raw as Map<String, dynamic>;
    return _Player(
      data['life'] as int,
      poison: data['poison'] as int,
      damage: Map<String, int>.from(data['damage'] as Map),
    );
  }

  final int life;
  final int poison;
  final Map<String, int> damage;

  bool get lostToCommander => hasLethalMesaCommanderDamage(damage);
  bool get isEliminated => life <= 0 || lostToCommander;

  // The session tracker treats eliminated seats as zero without altering life.
  int get sessionLife => isEliminated ? 0 : life;

  Map<String, Object> toJson() => {
    'life': life,
    'poison': poison,
    'damage': damage,
  };

  _Player copyWith({int? life, int? poison, Map<String, int>? damage}) =>
      _Player(
        life ?? this.life,
        poison: poison ?? this.poison,
        damage: damage ?? this.damage,
      );
}

class _Table {
  const _Table(this.startingLife, this.players, {this.match = 0});

  factory _Table.fresh(int count, int life, {int match = 0}) =>
      _Table(life, List.generate(count, (_) => _Player(life)), match: match);

  factory _Table.fromJson(Object? raw) {
    final data = raw as Map<String, dynamic>;
    final players = (data['players'] as List).map(_Player.fromJson).toList();
    final life = data['startingLife'] as int;
    if (players.length < 2 || players.length > 6 || life < 1 || life > 999) {
      throw const FormatException('Mesa inválida.');
    }
    final match = data['match'];
    return _Table(life, players, match: match is int && match >= 0 ? match : 0);
  }

  final int startingLife, match;
  final List<_Player> players;

  Map<String, Object> toJson() => {
    'startingLife': startingLife,
    'match': match,
    'players': players.map((player) => player.toJson()).toList(),
  };
}

class MiaugicMesaPageState extends State<MiaugicMesaPage> {
  _Table _table = _Table.fresh(4, 40);
  final _undo = <_Table>[];
  final _undoEvents = <MesaHistoryEntry?>[];
  final _history = MesaHistory();
  final _results = MesaMatchResults();
  final _recent = <MesaRecentUse>[];
  final _activeDecks = <int, MesaDeckChoice>{};

  void _pruneRecent() {
    final ids = _results.newestFirst.map((result) => result.id).toSet();
    _recent.removeWhere((use) => !ids.contains(use.matchId));
  }

  final _cloud = _supportsResultsBackup ? configuredVictoryCloud() : null;

  ValueListenable<Object>? get ligaMagicAccountScope =>
      _cloud?.ligaAccountScope;

  ({String key, DateTime expiresAt})? get ligaPriceHistoryAccess =>
      mounted ? _cloud?.ligaPriceHistoryAccess : null;

  Future<bool> canUseLigaMagicPilot() async {
    final cloud = _cloud;
    if (!mounted || cloud == null) return false;
    final allowed = await cloud.ligaMagicPilotReady();
    return mounted && allowed;
  }

  Future<Object?> lookupLowestLigaMagicPrice(Map<String, String> card) async {
    final cloud = _cloud;
    if (!mounted || cloud == null || card['mode'] != 'cheapest_edition') {
      throw StateError('Consulta indisponível.');
    }
    return cloud.ligaMagicPrice(card);
  }

  final _playerNames = List<String?>.filled(6, null);
  List<int> _seatOrder = List.generate(6, (index) => index);

  int _playerAtSlot(int slot) => _seatOrder
      .where((player) => player < _table.players.length)
      .elementAt(slot);

  void _swapPlayers(int first, int second) {
    if (first == second ||
        first < 0 ||
        second < 0 ||
        first >= _table.players.length ||
        second >= _table.players.length) {
      return;
    }
    _stopLifeHold();
    final a = _seatOrder.indexOf(first);
    final b = _seatOrder.indexOf(second);
    setState(() {
      _seatOrder[a] = second;
      _seatOrder[b] = first;
      _artToolsSeat = null;
    });
    // Only the visual permutation changes. History, damage sources, undo and
    // session rank continue referring to the original logical player seats.
    _persist();
  }

  bool _matchFinished = false;
  bool _finishDialogOpen = false;
  bool _sessionManaged = false;
  DateTime? _sessionStartedAt;
  final _sessionEliminations = <int>[];
  bool _sessionSetupOpen = false;
  int? _startingSeat;
  bool _openingPending = false;
  bool _openingRolling = false;
  List<Map<int, int>> _openingRounds = const [];
  int _openingRound = 0;
  Timer? _openingTimer;

  Map<int, int> get _openingScores => _openingRounds[_openingRound];

  bool get _sessionActive => _sessionStartedAt != null && !_matchFinished;
  bool get _trackLiveHistory => !_sessionManaged || _sessionActive;
  int _matchSequence = 0;
  String get _matchId => 'mesa-${_table.match}';
  String _displayName(int seat) =>
      mesaPlayerDisplayName(_playerNames[seat], seat);
  final _seatArt = <int, MesaCardArt>{};
  final _partnerArt = <int, MesaCardArt>{};
  final _partnerSeats = <int>{};
  late final _artSearch = widget.artSearch ?? MesaArtSearch();
  int? _artToolsSeat;
  int? _commanderTarget;
  String? _commanderMatch;
  double _commanderSlideSign = 1;
  String _layoutId = 'default';
  MesaFacing _facing = MesaFacing.across;
  final _lifeStreaks = <int, int>{};
  final _lifeStreakTimers = <int, Timer>{};
  Timer? _lifeHoldTimer;
  ({int index, int delta, int match})? _lifeHold;
  static const _lifeHoldInterval = Duration(milliseconds: 700);
  static const _lifeStreakDuration = Duration(milliseconds: 1400);
  SharedPreferences? _preferences;
  bool _ready = false;
  bool _storageError = false;
  bool _resultEditPending = false;
  bool _resultEditUncertain = false;
  bool _deferredPersist = false;
  Future<void> _writes = Future.value();
  late final AppLifecycleListener _lifecycle;

  static const _seats = [
    Color(0xffa73f72),
    Color(0xff5b58a2),
    Color(0xff287565),
    Color(0xff9a531d),
    Color(0xff365e98),
    Color(0xff8a4d69),
  ];

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycleChange);
    unawaited(_restore());
  }

  @override
  void didUpdateWidget(covariant MiaugicMesaPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fullTable != widget.fullTable) _stopLifeHold();
  }

  @override
  void dispose() {
    _openingTimer?.cancel();
    _cloud?.close();
    _lifecycle.dispose();
    _clearLifeStreaks();
    super.dispose();
  }

  void _onLifecycleChange(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        (_lifeStreaks.isNotEmpty || _lifeHold != null)) {
      setState(_clearLifeStreaks);
    }
  }

  void _clearLifeStreaks() {
    _stopLifeHold();
    for (final timer in _lifeStreakTimers.values) {
      timer.cancel();
    }
    _lifeStreakTimers.clear();
    _lifeStreaks.clear();
  }

  void _showLifeStreak(int index, int delta, {bool repeat = false}) {
    _lifeStreakTimers.remove(index)?.cancel();
    final previous = _lifeStreaks[index];
    _lifeStreaks[index] =
        (delta.abs() == 1 || repeat) &&
            previous != null &&
            previous.sign == delta.sign
        ? previous + delta
        : delta;
    _lifeStreakTimers[index] = Timer(_lifeStreakDuration, () {
      if (!mounted) return;
      _lifeStreakTimers.remove(index);
      setState(() => _lifeStreaks.remove(index));
    });
  }

  Future<void> _restore() async {
    var table = _table;
    var undo = <_Table>[];
    var undoEvents = <MesaHistoryEntry?>[];
    try {
      final prefs = await SharedPreferences.getInstance();
      _preferences = prefs;
      if (prefs.getString(_storeKey) case final raw?) {
        final data = jsonDecode(raw) as Map<String, dynamic>;
        table = _Table.fromJson(data['table']);
        _results.restore(data['results']);
        if (data['recentUses'] case final List rows) {
          _recent.addAll(rows.take(1200).map(MesaRecentUse.fromJson).nonNulls);
          _pruneRecent();
        }
        if (data['activeDecks'] case final Map decks) {
          for (final entry in decks.entries) {
            final seat = int.tryParse(entry.key.toString());
            final value = entry.value;
            if (seat != null &&
                seat >= 0 &&
                seat < 6 &&
                value is Map &&
                value['id'] is String &&
                value['label'] is String) {
              _activeDecks[seat] = (
                id: value['id'] as String,
                label: value['label'] as String,
              );
            }
          }
        }
        _matchFinished =
            data['matchFinished'] == true ||
            _results.newestFirst.any(
              (result) => result.id == 'mesa-${table.match}',
            );
        _sessionManaged = data['sessionManaged'] == true;
        if (data['sessionStartedAt'] case final String started) {
          if (!_matchFinished) {
            _sessionStartedAt = DateTime.tryParse(started)?.toUtc();
          }
        }
        if (!_matchFinished && _sessionManaged) {
          final starter = data['startingSeat'];
          if (starter is int &&
              starter >= 0 &&
              starter < table.players.length) {
            _startingSeat = starter;
          }
          final opening = data['openingScores'];
          if (!_sessionActive &&
              _startingSeat != null &&
              opening is Map &&
              data['openingPending'] == true) {
            final scores = <int, int>{};
            for (final entry in opening.entries) {
              final seat = int.tryParse(entry.key.toString());
              final value = entry.value;
              if (seat != null &&
                  seat >= 0 &&
                  seat < table.players.length &&
                  value is int &&
                  value >= 1 &&
                  value <= 20) {
                scores[seat] = value;
              }
            }
            final high = scores[_startingSeat];
            if (high != null &&
                scores.entries.every(
                  (entry) => entry.key == _startingSeat || entry.value < high,
                )) {
              _openingRounds = [scores];
              _openingPending = true;
            }
          }
        }
        if (_sessionActive && data['eliminatedSeats'] is List) {
          final savedSeats = data['eliminatedSeats'] as List;
          for (final seat in savedSeats.whereType<int>()) {
            if (seat >= 0 &&
                seat < table.players.length &&
                table.players[seat].isEliminated &&
                !_sessionEliminations.contains(seat)) {
              _sessionEliminations.add(seat);
            }
          }
        }
        if (data['playerNames'] case final List names) {
          for (
            var i = 0;
            i < math.min(names.length, _playerNames.length);
            i++
          ) {
            final raw = names[i];
            _playerNames[i] = normalizeMesaPlayerName(
              raw is String ? raw : null,
            );
          }
        }
        final sequence = data['matchSequence'];
        _matchSequence = math.max(table.match, sequence is int ? sequence : 0);
        for (final result in _results.newestFirst) {
          if (result.id.startsWith('mesa-')) {
            _matchSequence = math.max(
              _matchSequence,
              int.tryParse(result.id.substring(5)) ?? 0,
            );
          }
        }
        final rawOrder = data['seatOrder'];
        if (rawOrder is List &&
            rawOrder.length == 6 &&
            rawOrder.every((item) => item is int && item >= 0 && item < 6) &&
            rawOrder.toSet().length == 6) {
          _seatOrder = rawOrder.cast<int>().toList();
        }
        _layoutId = mesaLayoutFor(
          table.players.length,
          data['layout'] is String ? data['layout'] as String : null,
        ).id;
        _facing = MesaFacing.values.firstWhere(
          (option) => option.name == data['facing'],
          orElse: () => MesaFacing.across,
        );
        // A damaged undo entry should not discard a valid live table.
        try {
          undo = (data['undo'] as List)
              .map(_Table.fromJson)
              .take(_maxHistory)
              .toList();
        } on Object {
          undo = [];
        }
        final rawEvents = data['undoEvents'];
        undoEvents = List.generate(undo.length, (index) {
          if (rawEvents is! List || index >= rawEvents.length) return null;
          try {
            return MesaHistoryEntry.fromJson(rawEvents[index]);
          } on Object {
            return null;
          }
        });
        // Existing snapshots from older versions can include the previous
        // game. Do not resurrect discarded moves through such an undo.
        var undoStart = undo.length;
        while (undoStart > 0 &&
            undo[undoStart - 1].match == table.match &&
            undoEvents[undoStart - 1]?.kind != MesaHistoryKind.newGame) {
          undoStart--;
        }
        undo = undo.sublist(undoStart);
        undoEvents = undoEvents.sublist(undoStart);
        for (final (key, target) in [
          ('seatArt', _seatArt),
          ('partnerArt', _partnerArt),
        ]) {
          if (data[key] case final Map rawArt) {
            for (final entry in rawArt.entries) {
              final seat = int.tryParse(entry.key.toString());
              final art = MesaCardArt.fromJson(entry.value);
              if (seat != null && seat >= 0 && seat < 6 && art != null) {
                target[seat] = art;
              }
            }
          }
        }
        if (data['partnerSeats'] case final List seats) {
          _partnerSeats.addAll(
            seats.whereType<int>().where((n) => n >= 0 && n < 6),
          );
        }
        _history.restore(
          data['history'],
          truncated: data['historyTruncated'] == true,
        );
      }
    } catch (_) {
      _storageError = true;
    }
    if (!mounted) return;
    setState(() {
      _table = table;
      _undo.addAll(undo);
      _undoEvents.addAll(undoEvents);
      _ready = true;
    });
  }

  void _persist() {
    if (_resultEditUncertain) return;
    if (_resultEditPending) {
      _deferredPersist = true;
      return;
    }
    _pruneRecent();
    final snapshot = _snapshot();
    _writes = _writes.then((_) async {
      try {
        final prefs = _preferences ??= await SharedPreferences.getInstance();
        final saved = await prefs.setString(_storeKey, snapshot);
        if (mounted && _storageError == saved) {
          setState(() => _storageError = !saved);
        }
      } catch (_) {
        if (mounted && !_storageError) setState(() => _storageError = true);
      }
    });
  }

  String _snapshot({
    ({MesaMatchResults results, List<MesaRecentUse> recent})? completion,
  }) => jsonEncode({
    'table': _table.toJson(),
    'matchSequence': _matchSequence,
    'playerNames': _playerNames,
    'matchFinished': completion != null || _matchFinished,
    if (_sessionManaged) 'sessionManaged': true,
    if (completion == null && !_matchFinished && _startingSeat != null)
      'startingSeat': _startingSeat,
    if (completion == null && _openingPending) ...{
      'openingPending': true,
      'openingScores': {
        for (final entry in _openingRounds.last.entries)
          entry.key.toString(): entry.value,
      },
    },
    if (completion == null && _sessionActive)
      'sessionStartedAt': _sessionStartedAt!.toUtc().toIso8601String(),
    if (completion == null && _sessionActive)
      'eliminatedSeats': _sessionEliminations,
    'results': (completion?.results ?? _results).toJson(),
    'recentUses': (completion?.recent ?? _recent)
        .map((use) => use.toJson())
        .toList(),
    'activeDecks': {
      for (final entry in _activeDecks.entries)
        entry.key.toString(): {
          'id': entry.value.id,
          'label': entry.value.label,
        },
    },
    'layout': _layoutId,
    'seatOrder': _seatOrder,
    'seatArt': {
      for (final entry in _seatArt.entries)
        entry.key.toString(): entry.value.toJson(),
    },
    'partnerArt': {
      for (final entry in _partnerArt.entries)
        entry.key.toString(): entry.value.toJson(),
    },
    'partnerSeats': _partnerSeats.toList(),
    'facing': _facing.name,
    'undo': _undo.map((table) => table.toJson()).toList(),
    'undoEvents': _undoEvents.map((event) => event?.toJson()).toList(),
    'history': _history.toJson(),
    'historyTruncated': _history.truncated,
  });

  void _change(_Table table, MesaHistoryEntry event) {
    setState(() {
      if (_undo.length == _maxHistory) {
        _undo.removeAt(0);
        _undoEvents.removeAt(0);
      }
      _undo.add(_table);
      _undoEvents.add(event);
      _checkSessionTransitions(_table, table);
      _table = table;
      if (_trackLiveHistory) _history.add(event);
    });
    _persist();
  }

  void _undoMove() {
    if (_undo.isEmpty) return;
    _clearLifeStreaks();
    setState(() {
      final previous = _undo.removeLast();
      final event = _undoEvents.removeLast();
      _checkSessionTransitions(_table, previous);
      _table = previous;
      if (_trackLiveHistory) {
        final at = DateTime.now();
        _history.add(
          event?.reversedAt(at) ??
              MesaHistoryEntry(kind: MesaHistoryKind.restored, at: at),
        );
      }
    });
    _persist();
  }

  void _checkSessionTransitions(_Table previous, _Table next) {
    if (!_sessionActive) return;
    updateMesaSessionEliminations(
      _sessionEliminations,
      [for (final player in previous.players) player.sessionLife],
      [for (final player in next.players) player.sessionLife],
    );
  }

  void _replacePlayer(int index, _Player player, MesaHistoryEntry event) {
    final players = [..._table.players]..[index] = player;
    _change(_Table(_table.startingLife, players, match: _table.match), event);
  }

  void _stopLifeHold([int? index, int? delta]) {
    final hold = _lifeHold;
    if (index != null && (hold?.index != index || hold?.delta != delta)) return;
    _lifeHoldTimer?.cancel();
    _lifeHoldTimer = null;
    _lifeHold = null;
  }

  void _startLifeHold(int index, int direction) {
    _stopLifeHold();
    if (!mounted || !_ready || index < 0 || index >= _table.players.length) {
      return;
    }
    final wasEliminated = _table.players[index].isEliminated;
    final delta = direction * 5;
    final hold = (index: index, delta: delta, match: _table.match);
    _lifeHold = hold;
    _life(index, delta, holding: true);
    if (wasEliminated || _table.players[index].isEliminated) {
      _stopLifeHold();
      return;
    }
    var expectedPlayer = _table.players[index];
    _lifeHoldTimer = Timer.periodic(_lifeHoldInterval, (_) {
      if (!mounted ||
          _lifeHold != hold ||
          _table.match != hold.match ||
          index >= _table.players.length ||
          !identical(expectedPlayer, _table.players[index]) ||
          _table.players[index].isEliminated) {
        _stopLifeHold();
        return;
      }
      _life(index, delta, holding: true, repeat: true);
      if (_table.players[index].isEliminated) {
        _stopLifeHold();
        return;
      }
      expectedPlayer = _table.players[index];
    });
  }

  void _life(
    int index,
    int delta, {
    bool holding = false,
    bool repeat = false,
  }) {
    if (delta == 0) return;
    if (!holding) _stopLifeHold();
    _showLifeStreak(index, delta, repeat: repeat);
    final player = _table.players[index];
    final life = player.life + delta;
    _replacePlayer(
      index,
      player.copyWith(life: life),
      MesaHistoryEntry(
        kind: MesaHistoryKind.life,
        at: DateTime.now(),
        player: index + 1,
        playerName: _playerNames[index],
        before: player.life,
        after: life,
      ),
    );
  }

  void _poison(int index, int delta) {
    _stopLifeHold();
    final player = _table.players[index];
    final value = math.max(0, player.poison + delta);
    if (value != player.poison) {
      _replacePlayer(
        index,
        player.copyWith(poison: value),
        MesaHistoryEntry(
          kind: MesaHistoryKind.poison,
          at: DateTime.now(),
          player: index + 1,
          playerName: _playerNames[index],
          before: player.poison,
          after: value,
        ),
      );
    }
  }

  void _commander(int target, MesaCommanderSource source, int delta) {
    _stopLifeHold();
    final player = _table.players[target];
    final edit = adjustMesaCommanderDamage(
      damage: player.damage,
      source: source,
      life: player.life,
      delta: delta,
    );
    if (edit == null) return;
    _replacePlayer(
      target,
      player.copyWith(life: edit.life, damage: edit.damage),
      MesaHistoryEntry(
        kind: MesaHistoryKind.commander,
        at: DateTime.now(),
        player: target + 1,
        playerName: _playerNames[target],
        attacker: source.seat + 1,
        attackerName: _playerNames[source.seat],
        commanderPartner: source.isPartner,
        before: edit.before,
        after: edit.after,
        lifeBefore: player.life,
        lifeAfter: edit.life,
      ),
    );
  }

  MesaHistoryEntry _setupEvent(MesaHistoryKind kind, int count, int life) =>
      MesaHistoryEntry(
        kind: kind,
        at: DateTime.now(),
        before: _table.players.length,
        after: count,
        lifeBefore: _table.startingLife,
        lifeAfter: life,
      );

  Future<void> _chooseSeatToRename() async {
    final seat = await showDialog<int>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Nomes dos jogadores'),
        children: [
          for (var i = 0; i < _table.players.length; i++)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, i),
              child: Text(_displayName(i)),
            ),
        ],
      ),
    );
    if (mounted && seat != null) await _renameSeat(seat);
  }

  Future<void> _renameSeat(int seat) async {
    final input = await showDialog<String>(
      context: context,
      builder: (_) => _SeatNameDialog(
        seat: seat,
        name: _playerNames[seat],
        recentNames: mesaRecentNames(_results.newestFirst),
      ),
    );
    if (!mounted || input == null) return;
    final name = normalizeMesaPlayerName(input);
    if (_playerNames[seat] == name) return;
    setState(() {
      _playerNames[seat] = name;
      _activeDecks.remove(seat);
    });
    _persist();
  }

  List<int> get _survivors => [
    for (var seat = 0; seat < _table.players.length; seat++)
      if (!_table.players[seat].isEliminated) seat,
  ];

  String? _commanderFromArt(int seat) {
    final primary = normalizeMesaDeckName(_seatArt[seat]?.name);
    final partner = _partnerSeats.contains(seat)
        ? normalizeMesaDeckName(_partnerArt[seat]?.name)
        : null;
    if (primary == null || partner == null) return primary ?? partner;
    const separator = ' + ';
    final budget = mesaDeckNameLimit - separator.length;
    if (primary.runes.length + partner.runes.length <= budget) {
      return '$primary$separator$partner';
    }
    // Keep both sources intelligible in the archive, even with unusual long
    // titles: preserve both sides and prefer shortening at word boundaries.
    final firstBudget = math.min(
      primary.runes.length,
      math.max(budget ~/ 2, budget - partner.runes.length),
    );
    return '${_abbreviateCommander(primary, firstBudget)}$separator'
        '${_abbreviateCommander(partner, budget - firstBudget)}';
  }

  String _abbreviateCommander(String name, int limit) {
    if (name.runes.length <= limit) return name;
    final prefix = String.fromCharCodes(name.runes.take(limit - 1));
    final boundary = prefix.lastIndexOf(' ');
    return '${boundary > 0 ? prefix.substring(0, boundary) : prefix}…';
  }

  Future<void> _startSession() async {
    if (!_ready || _sessionActive || _sessionSetupOpen || _openingPending) {
      return;
    }
    _sessionSetupOpen = true;
    MesaSessionSetup? setup;
    try {
      setup = await showDialog<MesaSessionSetup>(
        context: context,
        builder: (_) => MesaSessionSetupDialog(
          seats: _table.players.length,
          names: _playerNames,
          search: _artSearch,
          art: _seatArt,
          partners: _partnerArt,
          partnerSeats: _partnerSeats,
          results: _results.newestFirst,
          recent: List.of(_recent),
        ),
      );
    } finally {
      _sessionSetupOpen = false;
    }
    final selected = setup;
    if (!mounted || selected == null || _sessionActive || _openingPending) {
      return;
    }
    final draw = MesaOpeningDraw(
      selected.seats,
      widget.openingRandom ?? math.Random(),
    );
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    setState(() {
      _clearLifeStreaks();
      _artToolsSeat = null;
      _table = _Table.fresh(
        selected.seats,
        _table.startingLife,
        match: ++_matchSequence,
      );
      _layoutId = mesaLayoutFor(selected.seats, _layoutId).id;
      _matchFinished = false;
      _sessionManaged = true;
      _sessionStartedAt = null;
      _startingSeat = draw.winner;
      _openingPending = true;
      _openingRounds = draw.rounds;
      _openingRound = reducedMotion ? draw.rounds.length - 1 : 0;
      _openingRolling = !reducedMotion;
      _commanderTarget = null;
      _commanderMatch = null;
      _sessionEliminations.clear();
      _history.clear();
      _undo.clear();
      _undoEvents.clear();
      _playerNames.setAll(0, selected.names);
      _activeDecks
        ..clear()
        ..addAll(selected.decks);
      _seatArt
        ..clear()
        ..addAll(selected.art);
      _partnerArt
        ..clear()
        ..addAll(selected.partners);
      _partnerSeats
        ..clear()
        ..addAll(selected.partnerSeats);
    });
    _persist();
    if (_openingRolling) _animateOpeningRound();
  }

  void _animateOpeningRound() {
    _openingTimer?.cancel();
    _openingTimer = Timer(const Duration(milliseconds: 800), () {
      if (!mounted || !_openingPending) return;
      setState(() => _openingRolling = false);
      if (_openingRound < _openingRounds.length - 1) {
        _openingTimer = Timer(const Duration(milliseconds: 1000), () {
          if (!mounted || !_openingPending) return;
          setState(() {
            _openingRound++;
            _openingRolling = true;
          });
          _animateOpeningRound();
        });
      }
    });
  }

  bool get _openingComplete =>
      _openingPending &&
      !_openingRolling &&
      _openingRound == _openingRounds.length - 1;

  void _beginRolledSession() {
    if (!_openingComplete) return;
    setState(() {
      _openingPending = false;
      _openingRounds = const [];
      _openingRound = 0;
      _sessionStartedAt = DateTime.now().toUtc();
    });
    _persist();
  }

  void _toggleSession() {
    if (_sessionActive) {
      unawaited(_finishMatch());
    } else {
      unawaited(_startSession());
    }
  }

  Future<void> _finishMatch() async {
    final survivors = _survivors;
    final endedEarly = survivors.length > 1;
    if (_finishDialogOpen ||
        _matchFinished ||
        (endedEarly && !_sessionActive)) {
      return;
    }
    _finishDialogOpen = true;
    _stopLifeHold();
    final winner = survivors.length == 1 ? survivors.single : null;
    final match = _matchId;
    final summary = endedEarly
        ? 'Ainda há jogadores na partida. Encerrar e salvar sem vencedor?'
        : winner == null
        ? 'Todos foram eliminados. Registrar empate?'
        : '${_displayName(winner)} foi o único jogador não eliminado. '
              'Comandante: ${_commanderFromArt(winner) ?? 'Sem fundo escolhido'}.';
    var saving = false;
    var failed = false;
    MesaMatchResult? result;

    try {
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => StatefulBuilder(
          builder: (context, refresh) => PopScope(
            canPop: !saving,
            child: AlertDialog(
              scrollable: true,
              title: const Text('Confirmar resultado?'),
              content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(summary),
                  if (saving) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: const Text('Salvando resultado…'),
                    ),
                    const LinearProgressIndicator(),
                  ] else if (failed) ...[
                    const SizedBox(height: 12),
                    Semantics(
                      liveRegion: true,
                      child: const Text(
                        'Não foi possível confirmar a gravação. '
                        'O resultado e a sessão continuam disponíveis aqui.',
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(context),
                  child: Text(failed ? 'Voltar à partida' : 'Cancelar'),
                ),
                FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          if (saving || match != _matchId || _matchFinished) {
                            return;
                          }
                          final stillAlive = _survivors;
                          if (stillAlive.length != survivors.length ||
                              !stillAlive.every(survivors.contains)) {
                            Navigator.pop(context);
                            return;
                          }
                          final candidate = result ??= _captureResult(
                            match,
                            winner,
                            endedEarly,
                          );
                          refresh(() => saving = true);
                          final saved = await _saveMatchResult(candidate);
                          if (!context.mounted) return;
                          if (saved) {
                            Navigator.pop(context, true);
                          } else {
                            refresh(() {
                              saving = false;
                              failed = true;
                            });
                          }
                        },
                  child: Text(
                    failed ? 'Tentar salvar novamente' : 'Salvar resultado',
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (mounted && saved == true) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Resultado salvo neste dispositivo.')),
        );
      }
    } finally {
      _finishDialogOpen = false;
    }
  }

  MesaMatchResult _captureResult(String match, int? winner, bool endedEarly) {
    final startedAt = _sessionStartedAt;
    final names = _playerNames.take(_table.players.length).toList();
    final commanders = List.generate(_table.players.length, _commanderFromArt);
    final endedAt = DateTime.now();
    return MesaMatchResult(
      id: match,
      playedAt: endedAt,
      playerNames: names,
      playerDecks: commanders,
      playerDeckChoices: [
        for (var seat = 0; seat < names.length; seat++) _activeDecks[seat],
      ],
      winnerSeat: winner,
      startingSeat: _startingSeat,
      session: startedAt == null
          ? null
          : MesaSessionReport.capture(
              startedAt: startedAt,
              endedAt: endedAt,
              places: mesaSessionPlaces(
                seats: _table.players.length,
                eliminated: _sessionEliminations,
                winnerSeat: winner,
              ),
              newestFirst: _history.newestFirst,
              historyTruncated: _history.truncated,
              endedEarly: endedEarly,
            ),
    );
  }

  Future<bool> _saveMatchResult(MesaMatchResult result) async {
    if (_resultEditPending || _resultEditUncertain) return false;
    _resultEditPending = true;
    try {
      await _writes;
      if (!mounted || _matchFinished || result.id != _matchId) return false;
      final staged = MesaMatchResults();
      for (final entry in _results.newestFirst) {
        staged.record(entry);
      }
      if (!staged.record(result)) return false;

      final ids = staged.newestFirst.map((entry) => entry.id).toSet();
      final recent = [
        ..._recent.where((use) => ids.contains(use.matchId)),
        for (final (seat, name)
            in _playerNames.take(result.playerNames.length).indexed)
          if (normalizeMesaPlayerName(name) case final normalized?)
            MesaRecentUse(
              matchId: result.id,
              seat: seat,
              profile: MesaSeatProfile(
                name: normalized,
                art: _seatArt[seat],
                partnerArt: _partnerArt[seat],
                hasPartner: _partnerSeats.contains(seat),
              ),
              deck: _activeDecks[seat],
            ),
      ];
      final snapshot = _snapshot(completion: (results: staged, recent: recent));
      final prefs = _preferences ??= await SharedPreferences.getInstance();
      try {
        await prefs.setString(_storeKey, snapshot);
      } catch (_) {
        // A failed response can arrive after storage applied the write.
      }
      await prefs.reload();
      if (prefs.getString(_storeKey) != snapshot || !mounted) return false;

      setState(() {
        _results.record(result);
        _recent
          ..clear()
          ..addAll(recent);
        _matchFinished = true;
        _sessionStartedAt = null;
        _startingSeat = null;
        _sessionEliminations.clear();
        _storageError = false;
      });
      return true;
    } catch (_) {
      return false;
    } finally {
      _resumeMesaWrites();
    }
  }

  void _resumeMesaWrites() {
    _resultEditPending = false;
    if (_deferredPersist && !_resultEditUncertain) {
      _deferredPersist = false;
      _persist();
    }
  }

  Future<MesaMatchResult?> _editResult(MesaMatchResult result) async {
    if (!mounted || _resultEditPending || _resultEditUncertain) return null;
    List<LocalDeck> decks;
    try {
      decks = await DeckLibrary.load();
    } catch (_) {
      // Historical labels remain editable if the deck library is unavailable.
      decks = const [];
    }
    if (!mounted ||
        !_results.newestFirst.any((row) => identical(row, result))) {
      return null;
    }
    MesaMatchResult? updated;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MesaResultEditDialog(
        result: result,
        decks: decks,
        previousDeckLabels: {
          for (final (seat, choice) in result.playerDeckChoices.indexed)
            if (choice != null) seat: choice.label,
          for (final use in _recent)
            if (use.matchId == result.id && use.deck != null)
              use.seat: use.deck!.label,
        },
        onSave: (changes) async {
          updated = await _persistResultCorrection(result, changes);
          return updated != null;
        },
      ),
    );
    return saved == true ? updated : null;
  }

  Future<MesaMatchResult?> _persistResultCorrection(
    MesaMatchResult result,
    Map<int, MesaResultEdit> edits,
  ) async {
    if (_resultEditPending || _resultEditUncertain || edits.isEmpty) {
      return null;
    }
    _resultEditPending = true;
    try {
      await _writes;
      if (!mounted ||
          _storageError ||
          !_results.newestFirst.any((row) => identical(row, result)) ||
          edits.keys.any(
            (seat) => seat < 0 || seat >= result.playerNames.length,
          )) {
        return null;
      }
      final corrected = result.correctDecks({
        for (final entry in edits.entries)
          entry.key: (
            commander: entry.value.commander,
            deck: entry.value.savedDeck == null
                ? null
                : (
                    id: entry.value.savedDeck!.id,
                    label: entry.value.savedDeck!.name,
                  ),
          ),
      });
      final revisedRecent = [
        for (final entry in edits.entries)
          MesaRecentUse(
            matchId: result.id,
            seat: entry.key,
            profile: MesaSeatProfile(
              name: result.playerNames[entry.key],
              art: entry.value.savedDeck?.commander?.displayedArt,
              partnerArt: null,
              hasPartner: false,
            ),
            deck: corrected.playerDeckChoices[entry.key],
          ),
      ];
      final prefs = _preferences ??= await SharedPreferences.getInstance();
      await prefs.reload();
      final before = prefs.getString(_storeKey);
      if (before == null) return null;
      final decoded = jsonDecode(before);
      if (decoded is! Map<String, dynamic> ||
          decoded['results'] is! List ||
          (decoded['recentUses'] != null && decoded['recentUses'] is! List)) {
        return null;
      }
      final rows = List<Object?>.of(decoded['results'] as List);
      final indexes = [
        for (final (index, row) in rows.indexed)
          if (row is Map && row['id'] == result.id) index,
      ];
      if (indexes.length != 1 ||
          jsonEncode(
                MesaMatchResult.tryFromJson(rows[indexes.single])?.toJson(),
              ) !=
              jsonEncode(result.toJson())) {
        return null;
      }
      final recent = List<Object?>.of(
        decoded['recentUses'] as List? ?? const [],
      );
      bool target(Object? row) =>
          row is Map &&
          row['matchId'] == result.id &&
          edits.containsKey(row['seat']);

      final diskTarget = recent
          .where(target)
          .map(MesaRecentUse.fromJson)
          .toList();
      final currentTarget = _recent
          .where(
            (row) => row.matchId == result.id && edits.containsKey(row.seat),
          )
          .toList();
      if (diskTarget.any(
            (row) =>
                row == null ||
                mesaNameKey(row.profile.name) !=
                    mesaNameKey(result.playerNames[row.seat]),
          ) ||
          diskTarget.map((row) => row!.seat).toSet().length !=
              diskTarget.length ||
          jsonEncode(diskTarget.map((row) => row!.toJson()).toList()) !=
              jsonEncode(currentTarget.map((row) => row.toJson()).toList())) {
        return null;
      }
      rows[indexes.single] = corrected.toJson();
      // Edit the one stored snapshot rather than saving an intermediate
      // result and a separate recent-use mirror.
      decoded['results'] = rows;
      decoded['recentUses'] = [
        for (final row in recent)
          if (!target(row)) row,
        for (final row in revisedRecent) row.toJson(),
      ];
      final snapshot = jsonEncode(decoded);
      try {
        await prefs.setString(_storeKey, snapshot);
      } catch (_) {
        // A write error can occur after the underlying data changed; read back.
      }
      String? persisted;
      try {
        await prefs.reload();
        persisted = prefs.getString(_storeKey);
      } catch (_) {
        _resultEditUncertain = true;
      }
      if (persisted != snapshot) {
        if (persisted != before) _resultEditUncertain = true;
        if (_resultEditUncertain && mounted) {
          setState(() => _storageError = true);
        }
        return null;
      }
      if (!_results.replaceCorrected(result, corrected)) {
        _resultEditUncertain = true;
        if (mounted) setState(() => _storageError = true);
        return null;
      }
      _recent
        ..removeWhere(
          (row) => row.matchId == result.id && edits.containsKey(row.seat),
        )
        ..addAll(revisedRecent);
      if (mounted) setState(() => _storageError = false);
      return corrected;
    } catch (_) {
      return null;
    } finally {
      _resumeMesaWrites();
    }
  }

  Future<void> _deleteResult(MesaMatchResult result) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Apagar resultado?'),
        content: Text(
          '${_resultTitle(result)} · ${_resultDate(result.playedAt)}\n\n'
          'Só este registro será apagado neste dispositivo. '
          'A partida não será reaberta.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Apagar registro'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || !_results.remove(result.id)) return;
    _persist();
  }

  Future<String?> _exportResults() async {
    final saved = await _backupChannel.invokeMethod<bool>(
      'createDocument',
      encodeMesaResultsBackup(_results),
    );
    return saved == true
        ? 'Cópia de vitórias salva no arquivo escolhido.'
        : null;
  }

  void _invalidateCorrectedRecents(String matchId, Set<int> seats) {
    // Backups carry deck labels/IDs, not verified artwork snapshots. Remove
    // only an outdated mirror for the corrected participants. The corrected
    // record still provides its deck/commander names to recent suggestions.
    _recent.removeWhere(
      (use) => use.matchId == matchId && seats.contains(use.seat),
    );
  }

  String _correctionNotice(MesaBackupMerge merged) => [
    if (merged.corrected > 0) '${merged.corrected} resultado(s) corrigido(s).',
    if (merged.conflicts > 0)
      '${merged.conflicts} conflito(s): mantive os resultados locais sem sobrescrever.',
  ].join(' ');

  Future<String?> _importResults(BuildContext sheetContext) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'Backup de vitórias',
          extensions: ['json'],
          mimeTypes: ['application/json'],
        ),
      ],
    );
    if (file == null || !mounted || !sheetContext.mounted) return null;
    final bytes = <int>[];
    await for (final chunk in file.openRead()) {
      if (bytes.length + chunk.length > mesaResultsBackupMaxBytes) {
        throw const FormatException('O arquivo é grande demais.');
      }
      bytes.addAll(chunk);
    }
    if (!mounted || !sheetContext.mounted) return null;
    final imported = mergeMesaResultsBackup(
      _results,
      decodeMesaResultsBackup(bytes),
      onCorrected: _invalidateCorrectedRecents,
    );
    final notice = _correctionNotice(imported);
    if (imported.added == 0 && imported.corrected == 0 && !_storageError) {
      return notice.isEmpty ? 'Nenhuma partida nova encontrada.' : notice;
    }
    _persist();
    await _writes;
    if (_storageError) {
      return 'As partidas foram lidas, mas não consegui salvá-las no celular. '
          'Guarde o arquivo e tente de novo.';
    }
    if (imported.added == 0) {
      return notice.isEmpty ? 'Histórico salvo no celular.' : notice;
    }
    return [
      '${imported.added} partida(s) importada(s).',
      '${imported.duplicates} já estava(m) no histórico.',
      if (notice.isNotEmpty) notice,
    ].join(' ');
  }

  /// The host can open the archive from its top bar without changing tabs.
  Future<void> showResults() async {
    if (!_ready || !mounted) return;
    var backupBusy = false;
    String? backupNotice;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          Future<void> backup(Future<String?> Function() operation) async {
            if (backupBusy) return;
            refresh(() {
              backupBusy = true;
              backupNotice = null;
            });
            String? notice;
            try {
              notice = await operation();
            } on FormatException {
              notice = 'Escolha um arquivo válido de backup de vitórias.';
            } on StateError catch (error) {
              notice = error.message;
            } catch (_) {
              notice = 'Não foi possível usar o arquivo. Tente de novo.';
            } finally {
              if (context.mounted) {
                refresh(() {
                  backupBusy = false;
                  backupNotice = notice;
                });
              }
            }
          }

          final backupEnabled = _supportsResultsBackup && !backupBusy;
          return _ResultsSheet(
            entries: _results.newestFirst,
            finished: _matchFinished,
            sessionActive: _sessionActive,
            survivors: _survivors.length,
            winner: _survivors.length == 1
                ? _displayName(_survivors.single)
                : null,
            commander: _survivors.length == 1
                ? _commanderFromArt(_survivors.single)
                : null,
            onFinish: backupBusy
                ? null
                : () async {
                    await _finishMatch();
                    if (context.mounted) refresh(() {});
                  },
            onOpen: (result) async {
              await Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => MesaSessionReportPage(
                    result: result,
                    onEdit: _editResult,
                  ),
                ),
              );
              if (context.mounted) refresh(() {});
            },
            onEdit: (result) async {
              await _editResult(result);
              if (context.mounted) refresh(() {});
            },
            onDelete: (result) async {
              await _deleteResult(result);
              if (context.mounted) refresh(() {});
            },
            onExport: backupEnabled && _results.newestFirst.isNotEmpty
                ? () => backup(_exportResults)
                : null,
            onImport: backupEnabled
                ? () => backup(() => _importResults(context))
                : null,
            onCloud: _cloud == null || backupBusy
                ? null
                : () async {
                    await showDialog<void>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => VictoryCloudDialog(
                        cloud: _cloud,
                        exportResults: () => _results.newestFirst.isEmpty
                            ? null
                            : encodeMesaResultsBackup(_results),
                        restore: (results) async {
                          if (!mounted) return 'Abra o histórico novamente.';
                          final merged = mergeMesaResultsBackup(
                            _results,
                            results,
                            onCorrected: _invalidateCorrectedRecents,
                          );
                          if (merged.added > 0 ||
                              merged.corrected > 0 ||
                              _storageError) {
                            _persist();
                          }
                          await _writes;
                          if (_storageError) {
                            return 'Não consegui salvar no celular. A cópia na nuvem continua disponível.';
                          }
                          return [
                            '${merged.added} partida(s) restaurada(s).',
                            if (_correctionNotice(merged).isNotEmpty)
                              _correctionNotice(merged),
                          ].join(' ');
                        },
                      ),
                    );
                    if (context.mounted) refresh(() {});
                  },
            backupNotice: backupNotice,
          );
        },
      ),
    );
  }

  Future<void> _openHistory() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => MiaugicMesaHistorySheet(
      entries: _history.newestFirst,
      truncated: _history.truncated,
    ),
  );

  void _applySettings(int count, int life) {
    if (count == _table.players.length && life == _table.startingLife) return;
    final untouched =
        _undo.isEmpty &&
        _table.players.every(
          (player) =>
              player.life == _table.startingLife &&
              player.poison == 0 &&
              player.damage.isEmpty,
        );
    final event = _setupEvent(MesaHistoryKind.settings, count, life);
    if (untouched) {
      _change(_Table.fresh(count, life, match: _table.match), event);
      return;
    }
    final players = List.generate(count, (index) {
      if (index >= _table.players.length) return _Player(life);
      final player = _table.players[index];
      return player.copyWith(
        damage: filterMesaCommanderDamage(player.damage, count),
      );
    });
    _change(_Table(life, players, match: _table.match), event);
  }

  void _applyAppearance(String layout, MesaFacing facing) {
    if (_layoutId == layout && _facing == facing) return;
    setState(() {
      _layoutId = layout;
      _facing = facing;
    });
    // Presentation choices are not gameplay events and are not undone by life.
    _persist();
  }

  Future<void> _openGroups() async {
    if (!_ready || _sessionSetupOpen) return;
    final prefs = _preferences;
    if (prefs == null) return;
    final roster = [
      for (var seat = 0; seat < _table.players.length; seat++)
        MesaGroupSeat(
          name: _playerNames[seat],
          art: _seatArt[seat],
          partnerArt: _partnerArt[seat],
          hasPartner: _partnerSeats.contains(seat),
        ),
    ];
    final group = await showDialog<MesaGroup>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MesaGroupsDialog(
        store: MesaGroupsStore(prefs),
        roster: roster,
        canApply: !_sessionActive,
      ),
    );
    if (!mounted || group == null || _sessionActive) return;
    setState(() {
      _clearLifeStreaks();
      _artToolsSeat = null;
      _commanderTarget = null;
      _commanderMatch = null;
      _table = _Table.fresh(
        group.seats.length,
        _table.startingLife,
        match: ++_matchSequence,
      );
      _layoutId = mesaLayoutFor(group.seats.length, _layoutId).id;
      _matchFinished = false;
      _sessionManaged = false;
      _sessionStartedAt = null;
      _startingSeat = null;
      _sessionEliminations.clear();
      _history.clear();
      _undo.clear();
      _undoEvents.clear();
      _playerNames.fillRange(0, _playerNames.length, null);
      _activeDecks.clear();
      _seatArt.clear();
      _partnerArt.clear();
      _partnerSeats.clear();
      for (final (index, seat) in group.seats.indexed) {
        _playerNames[index] = seat.name;
        if (seat.art case final art?) _seatArt[index] = art;
        if (seat.hasPartner) {
          _partnerSeats.add(index);
          if (seat.partnerArt case final art?) _partnerArt[index] = art;
        }
      }
    });
    _persist();
  }

  Future<void> _openSettings() async {
    if (_lifeStreaks.isNotEmpty) setState(_clearLifeStreaks);
    final result =
        await showDialog<
          ({int count, int life, bool reset, String layout, MesaFacing facing})
        >(
          context: context,
          builder: (_) => _MesaSettings(
            count: _table.players.length,
            life: _table.startingLife,
            layout: _layoutId,
            facing: _facing,
            sessionActive: _sessionActive,
          ),
        );
    if (!mounted || result == null) return;
    if (_sessionActive || !result.reset) {
      if (!_sessionActive) _applySettings(result.count, result.life);
      _applyAppearance(result.layout, result.facing);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reiniciar a mesa?'),
        content: Text(
          'Os ${result.count} jogadores terão ${result.life} de vida. '
          'Veneno e dano de comandante voltarão a zero. '
          'O histórico de jogadas será apagado e não poderá voltar. '
          'Resultados de partidas, nomes e fundos ficam guardados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reiniciar'),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) {
      setState(() {
        _table = _Table.fresh(
          result.count,
          result.life,
          match: ++_matchSequence,
        );
        _layoutId = result.layout;
        _facing = result.facing;
        _matchFinished = false;
        _sessionManaged = false;
        _sessionStartedAt = null;
        _startingSeat = null;
        _sessionEliminations.clear();
        _history.clear();
        _undo.clear();
        _undoEvents.clear();
      });
      _persist();
    }
  }

  Future<void> _openArt([int index = 0]) => _openSeatArt(index);

  Future<void> _openSeatArt(int index, {bool choosePartner = false}) async {
    if (_artToolsSeat != null) setState(() => _artToolsSeat = null);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => MesaArtSheet(
        search: _artSearch,
        seats: _table.players.length,
        selected: _seatArt,
        partners: _partnerArt,
        partnerSeats: _partnerSeats,
        onPartnerToggle: (seat, active) {
          if (!mounted || seat >= _table.players.length) return;
          setState(() {
            _activeDecks.remove(seat);
            if (active) {
              _partnerSeats.add(seat);
            } else {
              _partnerSeats.remove(seat);
            }
          });
          _persist();
        },
        initialSeat: index,
        initialEditingPartner: choosePartner,
        onSelection: (seat, partner, art) {
          final target = partner ? _partnerArt : _seatArt;
          if (!mounted || seat >= _table.players.length) return;
          setState(() {
            _activeDecks.remove(seat);
            if (art == null) {
              target.remove(seat);
            } else {
              target[seat] = art;
              if (partner) _partnerSeats.add(seat);
            }
          });
          _persist();
        },
      ),
    );
  }

  Future<void> _openSeatProfile(int seat) async {
    if (_artToolsSeat != null) setState(() => _artToolsSeat = null);
    final match = _matchId;
    final profile = MesaSeatProfile(
      name: _displayName(seat),
      art: _seatArt[seat],
      partnerArt: _partnerArt[seat],
      hasPartner: _partnerSeats.contains(seat),
    );
    MesaSeatProfile? selected;
    try {
      selected = await showMesaSeatProfiles(context, current: profile);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('Não foi possível abrir os perfis.')),
        );
      }
      return;
    }
    if (!mounted ||
        selected == null ||
        _matchId != match ||
        seat >= _table.players.length) {
      return;
    }
    final saved = selected;
    setState(() {
      _playerNames[seat] = saved.name;
      _activeDecks.remove(seat);
      if (saved.art case final art?) {
        _seatArt[seat] = art;
      } else {
        _seatArt.remove(seat);
      }
      if (saved.partnerArt case final art?) {
        _partnerArt[seat] = art;
      } else {
        _partnerArt.remove(seat);
      }
      if (saved.hasPartner) {
        _partnerSeats.add(seat);
      } else {
        _partnerSeats.remove(seat);
      }
    });
    _persist();
  }

  Future<void> _eliminateSeat(int seat) async {
    _stopLifeHold();
    final match = _matchId;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Eliminar ${_displayName(seat)}?'),
        content: const Text('A vida vai a zero. Dá pra desfazer pela mesa.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        _matchId != match ||
        seat >= _table.players.length) {
      return;
    }
    setState(() => _artToolsSeat = null);
    final player = _table.players[seat];
    if (!player.isEliminated) _life(seat, -player.life);
  }

  Future<void> _openDetails(
    int index, [
    _SeatDetails section = _SeatDetails.all,
  ]) async {
    _stopLifeHold();
    final showPoison = section != _SeatDetails.commander;
    final showCommander = section != _SeatDetails.poison;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, refreshSheet) {
          final player = _table.players[index];
          return FractionallySizedBox(
            heightFactor: .78,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              children: [
                Text(
                  _displayName(index),
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Text('Vida: ${player.life}'),
                if (player.lostToCommander)
                  const Text('Eliminado por dano de comandante'),
                const SizedBox(height: 10),
                if (section == _SeatDetails.all)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () async {
                        await _renameSeat(index);
                        if (context.mounted) refreshSheet(() {});
                      },
                      icon: const Icon(Icons.badge_outlined),
                      label: const Text('Editar nome'),
                    ),
                  ),
                if (section == _SeatDetails.all)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        unawaited(_openArt(index));
                      },
                      icon: const Icon(Icons.wallpaper_outlined),
                      label: const Text('Fundo do jogador'),
                    ),
                  ),
                if (showPoison) ...[
                  _DetailCounter(
                    label: 'Veneno',
                    value: player.poison,
                    decrease: () => refreshSheet(() => _poison(index, -1)),
                    increase: () => refreshSheet(() => _poison(index, 1)),
                  ),
                  if (section == _SeatDetails.poison)
                    const Text('Veneno não altera a vida.'),
                ],
                if (showPoison && showCommander) const Divider(),
                if (showCommander) ...[
                  Text(
                    'Dano de comandante recebido',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const Text(
                    'Registre o dano de combate por origem. Somar dano '
                    'desconta da vida; corrigir para menos devolve essa vida. '
                    '21 ou mais de um único comandante elimina o jogador.',
                  ),
                  const SizedBox(height: 6),
                  for (
                    var attacker = 0;
                    attacker < _table.players.length;
                    attacker++
                  )
                    if (attacker != index) ...[
                      _commanderCounter(
                        index,
                        MesaCommanderSource(attacker),
                        player,
                        refreshSheet,
                      ),
                      if (_partnerSeats.contains(attacker) ||
                          player.damage.containsKey(
                            MesaCommanderSource(attacker, isPartner: true).key,
                          ))
                        _commanderCounter(
                          index,
                          MesaCommanderSource(attacker, isPartner: true),
                          player,
                          refreshSheet,
                        ),
                    ],
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _commanderCounter(
    int target,
    MesaCommanderSource source,
    _Player player,
    StateSetter refreshSheet,
  ) => _DetailCounter(
    label: switch ((_playerNames[source.seat], source.isPartner)) {
      (final String name, true) => 'Parceiro de $name',
      (final String name, false) => 'De $name',
      (null, true) => 'Parceiro do jogador ${source.seat + 1}',
      (null, false) => 'Do jogador ${source.seat + 1}',
    },
    detail: 'dano de comandante',
    value: player.damage[source.key] ?? 0,
    decrease: () => refreshSheet(() => _commander(target, source, -1)),
    increase: () => refreshSheet(() => _commander(target, source, 1)),
  );

  Widget _side(int from, int to, {required bool across}) => Expanded(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = from; index < to; index++) ...[
          if (index > from) const SizedBox(width: 5),
          Expanded(child: _seat(_playerAtSlot(index), across ? 2 : 0)),
        ],
      ],
    ),
  );

  void _showCommanderTable(int? target, {double slideSign = 1}) {
    setState(() {
      _commanderSlideSign = slideSign;
      _commanderTarget = target;
      _commanderMatch = target == null ? null : _matchId;
      _artToolsSeat = null;
    });
  }

  Widget _seat(int index, int automaticTurns) => _openingPending
      ? _openingSeat(index, automaticTurns)
      : DragTarget<int>(
          key: ValueKey('mesa-player-drop-${index + 1}'),
          onWillAcceptWithDetails: (details) =>
              details.data != index &&
              details.data >= 0 &&
              details.data < _table.players.length,
          onAcceptWithDetails: (details) => _swapPlayers(details.data, index),
          builder: (context, candidate, rejected) => Stack(
            fit: StackFit.expand,
            children: [
              _orientedSeat(index, automaticTurns),
              if (_commanderMatch != _matchId ||
                  _commanderTarget == null ||
                  _commanderTarget! >= _table.players.length)
                Align(
                  alignment: switch ((_facing.turns ?? automaticTurns) % 4) {
                    1 => Alignment.bottomRight,
                    2 => Alignment.bottomLeft,
                    3 => Alignment.topLeft,
                    _ => Alignment.topRight,
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: LongPressDraggable<int>(
                      key: ValueKey('mesa-player-drag-${index + 1}'),
                      data: index,
                      dragAnchorStrategy: pointerDragAnchorStrategy,
                      feedback: _floatingPlayerFeedback(
                        index,
                        context,
                        above: {
                          1,
                          2,
                        }.contains((_facing.turns ?? automaticTurns) % 4),
                      ),
                      child: Tooltip(
                        // A long-press tooltip would compete with LongPressDraggable.
                        triggerMode: TooltipTriggerMode.manual,
                        message:
                            'Segure e arraste para mover ${_displayName(index)}',
                        child: Material(
                          color: Theme.of(context).colorScheme.surface,
                          shape: const CircleBorder(),
                          child: const SizedBox(
                            width: 28,
                            height: 28,
                            child: Icon(Icons.drag_indicator, size: 18),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (candidate.isNotEmpty)
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.primary,
                        width: 3,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );

  Widget _openingSeat(int index, int automaticTurns) {
    final winner = _openingComplete && _startingSeat == index;
    final score = _openingScores[index];
    final eligible = score != null;
    final rolling = _openingRolling && eligible;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final highlight = theme.brightness == Brightness.dark
        ? Colors.amberAccent
        : colors.primary;
    return RotatedBox(
      key: ValueKey('seat-orientation-${index + 1}'),
      quarterTurns: _facing.turns ?? automaticTurns,
      child: Semantics(
        button: _openingComplete,
        onTap: _openingComplete ? _beginRolledSession : null,
        label:
            '${_displayName(index)}, '
            '${rolling ? 'rolando D20' : score ?? 'fora do desempate'}'
            '${winner ? ', começa a partida' : ''}',
        child: DecoratedBox(
          key: ValueKey('mesa-opening-seat-${index + 1}'),
          decoration: BoxDecoration(
            color: Color.alphaBlend(
              _seats[index].withValues(alpha: .24),
              colors.surface,
            ),
            borderRadius: BorderRadius.circular(16),
            border: winner ? Border.all(color: highlight, width: 3) : null,
            boxShadow: winner
                ? [
                    BoxShadow(
                      color: highlight.withValues(alpha: .45),
                      blurRadius: 16,
                    ),
                  ]
                : const [],
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _displayName(index),
                      style: theme.textTheme.titleMedium,
                    ),
                    if (eligible)
                      MesaOpeningDie(
                        key: ValueKey('opening-d20-$index-$_openingRound'),
                        value: score,
                        rolling: rolling,
                      )
                    else
                      const Text('Fora do desempate'),
                    if (winner)
                      Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colors.primary,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'COMEÇA!',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.onPrimary,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    if (_openingComplete)
                      const Text('Toque para iniciar')
                    else if (!_openingRolling && eligible)
                      const Text('Desempate'),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _floatingPlayerFeedback(
    int index,
    BuildContext context, {
    required bool above,
  }) {
    final colors = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      key: ValueKey('mesa-player-drag-feedback-${index + 1}'),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 160),
      tween: Tween(begin: reduceMotion ? 1.0 : 0.0, end: 1.0),
      curve: Curves.easeOutCubic,
      builder: (context, lift, child) => Transform.translate(
        // Lift away from the grip edge; the DragTarget still uses the
        // original pointer position and logical player index.
        offset: Offset(-70, above ? -66 - 12 * lift : 4 - 8 * lift),
        child: Transform.scale(
          scale: 1 + 0.05 * lift,
          child: Material(
            elevation: 2 + 10 * lift,
            borderRadius: BorderRadius.circular(14),
            color: Color.alphaBlend(
              _seats[index].withValues(alpha: .30),
              colors.surface,
            ),
            child: child,
          ),
        ),
      ),
      child: SizedBox(
        width: 140,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _displayName(index),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                '${_table.players[index].life}',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _orientedSeat(int index, int automaticTurns) {
    final selected = _commanderTarget;
    final target =
        _commanderMatch == _matchId &&
            selected != null &&
            selected < _table.players.length
        ? selected
        : null;
    void toggle() => _showCommanderTable(target == null ? index : null);
    var drag = 0.0;
    return RotatedBox(
      key: ValueKey('seat-orientation-${index + 1}'),
      quarterTurns: _facing.turns ?? automaticTurns,
      child: Semantics(
        customSemanticsActions: {
          CustomSemanticsAction(
            label: target == null
                ? 'Dano de comandante na mesa'
                : 'Voltar ao jogo',
          ): toggle,
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => drag = 0,
          onHorizontalDragUpdate: (details) => drag += details.delta.dx,
          onHorizontalDragEnd: (details) {
            if (drag.abs() > 25 || (details.primaryVelocity ?? 0).abs() > 240) {
              _showCommanderTable(
                target == null ? index : null,
                slideSign: drag == 0
                    ? (details.primaryVelocity ?? 1).sign
                    : drag.sign,
              );
            }
          },
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 210),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (current, previous) => ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  for (final outgoing in previous)
                    IgnorePointer(child: ExcludeSemantics(child: outgoing)),
                  if (current != null) current,
                ],
              ),
            ),
            transitionBuilder: (child, animation) => SlideTransition(
              position: Tween<Offset>(
                begin: Offset(-_commanderSlideSign, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
            child: KeyedSubtree(
              key: ValueKey(('commander-table', target)),
              child: target == null
                  ? _normalSeat(index)
                  : _commanderTableSeat(index, target),
            ),
          ),
        ),
      ),
    );
  }

  Widget _commanderTableSeat(int index, int target) {
    final theme = Theme.of(context).colorScheme;
    final wash = Color.alphaBlend(
      _seats[index].withValues(alpha: .20),
      theme.surfaceContainerHighest,
    );
    final primary = MesaCommanderSource(index);
    final partner = MesaCommanderSource(index, isPartner: true);
    final damage = _table.players[target].damage;

    Widget counter(MesaCommanderSource source, String label) {
      final value = damage[source.key] ?? 0;
      final key = '${index + 1}-${source.isPartner ? 'partner' : 'primary'}';
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: ValueKey('mesa-commander-minus-$key'),
                tooltip: 'Retirar um dano: $label',
                onPressed: value == 0
                    ? null
                    : () => _commander(target, source, -1),
                icon: const Icon(Icons.remove),
              ),
              Text('$value', style: const TextStyle(fontSize: 28)),
              IconButton(
                key: ValueKey('mesa-commander-plus-$key'),
                tooltip: 'Somar um dano: $label',
                onPressed: () => _commander(target, source, 1),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
        ],
      );
    }

    return Material(
      color: wash,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: SizedBox.expand(
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: index == target
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('COMANDANTE', style: TextStyle(fontSize: 20)),
                      const Text('DANO QUE VOCÊ RECEBEU'),
                      TextButton.icon(
                        onPressed: () => _showCommanderTable(null),
                        icon: const Icon(Icons.arrow_back_rounded),
                        label: const Text('Voltar ao jogo'),
                      ),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_playerNames[index] ?? 'Jogador ${index + 1}'),
                      counter(primary, 'Comandante'),
                      if (_partnerSeats.contains(index) ||
                          damage.containsKey(partner.key))
                        counter(partner, 'Parceiro'),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _normalSeat(int index) => _Seat(
    match: _table.match,
    number: index + 1,
    name: _playerNames[index],
    color: _seats[index],
    player: _table.players[index],
    fullTable: widget.fullTable,
    lifeStreak: _lifeStreaks[index],
    change: (delta) => _life(index, delta),
    startHold: (direction) => _startLifeHold(index, direction),
    stopHold: (direction) => _stopLifeHold(index, direction * 5),
    openDetails: () => _openDetails(index),
    art: _seatArt[index],
    partnerArt: _partnerSeats.contains(index) ? _partnerArt[index] : null,
    artTools: _artToolsSeat == index,
    openArt: () => _openArt(index),
    openPartner: () => _openSeatArt(index, choosePartner: true),
    openProfile: () => _openSeatProfile(index),
    eliminate: () => _eliminateSeat(index),
    toggleArtTools: () => setState(() {
      _artToolsSeat = _artToolsSeat == index ? null : index;
    }),
    openPoison: () => _openDetails(index, _SeatDetails.poison),
    openCommander: () => _openDetails(index, _SeatDetails.commander),
  );

  Widget _board(int across, int count, double gap) {
    final layout = mesaLayoutFor(count, _layoutId);
    if (layout.id == 'default') {
      return Column(
        children: [
          _side(0, across, across: true),
          SizedBox(height: gap),
          _side(across, count, across: false),
        ],
      );
    }
    final seats = layout.seats.toList();
    return LayoutBuilder(
      builder: (context, bounds) => Stack(
        fit: StackFit.expand,
        children: [
          for (var i = 0; i < seats.length; i++)
            Positioned(
              left: bounds.maxWidth * seats[i].x + gap / 2,
              top: bounds.maxHeight * seats[i].y + gap / 2,
              width: math.max(0, bounds.maxWidth * seats[i].width - gap),
              height: math.max(0, bounds.maxHeight * seats[i].height - gap),
              child: _seat(_playerAtSlot(i), _automaticTurns(seats[i])),
            ),
        ],
      ),
    );
  }

  int _automaticTurns(
    ({double x, double y, double width, double height}) seat,
  ) {
    final centerY = seat.y + seat.height / 2;
    if (centerY < .5) return 2;
    if (centerY > .5) return 0;
    final centerX = seat.x + seat.width / 2;
    if (centerX < .5) return 1;
    if (centerX > .5) return 3;
    return 0;
  }

  Future<void> _openDice() async {
    _stopLifeHold();
    await showDialog<void>(
      context: context,
      builder: (_) => const MesaDiceDialog(),
    );
  }

  Widget _tableMenu({bool fullTable = false}) => PopupMenuButton<_TableAction>(
    enabled: _ready,
    tooltip: 'Opções da mesa',
    onSelected: (action) {
      switch (action) {
        case _TableAction.undo:
          _undoMove();
        case _TableAction.settings:
          unawaited(_openSettings());
        case _TableAction.history:
          unawaited(_openHistory());
        case _TableAction.art:
          unawaited(_openArt());
        case _TableAction.results:
          unawaited(showResults());
        case _TableAction.names:
          unawaited(_chooseSeatToRename());
        case _TableAction.session:
          _toggleSession();
        case _TableAction.groups:
          unawaited(_openGroups());
        case _TableAction.dice:
          unawaited(_openDice());
        case _TableAction.fullScreen:
          _stopLifeHold();
          widget.onEnterFullTable?.call();
        case _TableAction.normalScreen:
          _stopLifeHold();
          widget.onExitFullTable?.call();
      }
    },
    itemBuilder: (context) => [
      if (fullTable && widget.onExitFullTable != null)
        const PopupMenuItem(
          value: _TableAction.normalScreen,
          child: Text('Voltar para tela normal'),
        ),
      if (!fullTable && widget.onEnterFullTable != null)
        const PopupMenuItem(
          value: _TableAction.fullScreen,
          child: Text('Tela cheia horizontal'),
        ),
      if (fullTable)
        PopupMenuItem(
          value: _TableAction.session,
          child: _sessionActive
              ? Wrap(
                  spacing: 8,
                  children: [
                    const Text('Encerrar partida'),
                    MesaSessionClock(startedAt: _sessionStartedAt!),
                  ],
                )
              : const Text('Iniciar partida'),
        ),
      if (fullTable)
        PopupMenuItem(
          value: _TableAction.undo,
          enabled: _undo.isNotEmpty,
          child: const Text('Desfazer'),
        ),
      const PopupMenuItem(
        value: _TableAction.settings,
        child: Text('Configurar mesa'),
      ),
      if (fullTable)
        const PopupMenuItem(
          value: _TableAction.dice,
          child: Row(
            children: [
              Icon(Icons.casino_outlined),
              SizedBox(width: 8),
              Flexible(child: Text('Rolar dados')),
            ],
          ),
        ),
      const PopupMenuItem(
        value: _TableAction.groups,
        child: Text('Mesões salvos'),
      ),
      const PopupMenuItem(
        value: _TableAction.history,
        child: Text('Histórico da mesa'),
      ),
      if (fullTable)
        const PopupMenuItem(
          value: _TableAction.results,
          child: Text('Resultados das partidas'),
        ),
      if (fullTable)
        const PopupMenuItem(
          value: _TableAction.names,
          child: Text('Nomes dos jogadores'),
        ),
      if (fullTable)
        const PopupMenuItem(
          value: _TableAction.art,
          child: Text('Arte dos jogadores'),
        ),
    ],
    icon: fullTable ? null : const Icon(Icons.more_horiz_rounded),
    child: !fullTable
        ? null
        : Material(
            color: Theme.of(context).colorScheme.surface,
            shape: const CircleBorder(),
            elevation: 2,
            child: const SizedBox(
              width: 44,
              height: 44,
              child: Icon(Icons.more_horiz_rounded, size: 23),
            ),
          ),
  );

  Widget _fullTable(int across, int count) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: const EdgeInsets.all(4),
          child: _board(across, count, 4),
        ),
        Center(child: _tableMenu(fullTable: true)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = _table.players.length;
    final across = count ~/ 2;
    return ColoredBox(
      color: theme.colorScheme.surface,
      child: SafeArea(
        child: _openingPending
            ? GestureDetector(
                key: const ValueKey('mesa-opening-board'),
                behavior: HitTestBehavior.opaque,
                onTap: _openingComplete ? _beginRolledSession : null,
                child: Padding(
                  padding: const EdgeInsets.all(5),
                  child: _board(across, count, 5),
                ),
              )
            : widget.fullTable
            ? (_ready
                  ? _fullTable(across, count)
                  : const Center(child: CircularProgressIndicator()))
            : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 4, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Mesão',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Desfazer',
                          onPressed: _undo.isEmpty ? null : _undoMove,
                          icon: const Icon(Icons.undo_rounded),
                        ),
                        if (!widget.resultsInParent)
                          IconButton(
                            tooltip: 'Resultados das partidas',
                            onPressed: _ready ? showResults : null,
                            icon: const Icon(Icons.emoji_events_outlined),
                          ),
                        IconButton(
                          tooltip: 'Rolar dados',
                          onPressed: _ready ? _openDice : null,
                          icon: const Icon(Icons.casino_outlined),
                        ),
                        IconButton(
                          tooltip: 'Consultar regras',
                          onPressed: widget.onOpenRules,
                          icon: const Icon(Icons.menu_book_rounded),
                        ),
                        _tableMenu(),
                      ],
                    ),
                  ),
                  if (_ready)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        children: [
                          if (_sessionActive)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.timer_outlined, size: 18),
                                const SizedBox(width: 6),
                                MesaSessionClock(startedAt: _sessionStartedAt!),
                              ],
                            ),
                          TextButton.icon(
                            onPressed: _toggleSession,
                            icon: Icon(
                              _sessionActive
                                  ? Icons.flag_outlined
                                  : Icons.play_arrow_rounded,
                            ),
                            label: Text(
                              _sessionActive
                                  ? 'Encerrar partida'
                                  : 'Iniciar partida',
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (_storageError)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        'Não foi possível recuperar ou salvar a mesa neste dispositivo.',
                      ),
                    ),
                  if (!_ready)
                    const Expanded(
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(5, 0, 5, 5),
                        child: _board(across, count, 5),
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}

class _Seat extends StatelessWidget {
  const _Seat({
    required this.number,
    required this.match,
    required this.name,
    required this.color,
    required this.player,
    required this.fullTable,
    required this.lifeStreak,
    required this.change,
    required this.startHold,
    required this.stopHold,
    required this.openDetails,
    required this.openPoison,
    required this.openCommander,
    required this.art,
    required this.partnerArt,
    required this.artTools,
    required this.openArt,
    required this.openPartner,
    required this.openProfile,
    required this.eliminate,
    required this.toggleArtTools,
  });

  final int number, match;
  final String? name;
  final Color color;
  final _Player player;
  final bool fullTable;
  final int? lifeStreak;
  final ValueChanged<int> change, startHold, stopHold;
  final VoidCallback openDetails, openPoison, openCommander;
  final MesaCardArt? art, partnerArt;
  final bool artTools;
  final VoidCallback openArt,
      openPartner,
      openProfile,
      eliminate,
      toggleArtTools;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final normalSurface = Color.alphaBlend(
      color.withValues(alpha: dark ? .54 : .84),
      scheme.surface,
    );
    final surface = player.isEliminated
        ? Color.alphaBlend(const Color(0xaa000000), normalSurface)
        : normalSurface;
    // Choose between black and white at the WCAG contrast crossover.
    final ink = surface.computeLuminance() > .179
        ? const Color(0xff000000)
        : const Color(0xffffffff);
    // Commander damage is not cumulative across different opponents. Show
    // the highest single source on the card, with every source one tap away.
    final highest = maxMesaCommanderDamage(player.damage);
    Widget layers(BuildContext context, Widget? background) => Stack(
      fit: StackFit.expand,
      children: [
        if (background != null) background,
        _controls(background == null ? ink : Colors.white, highest),
        if ((art ?? partnerArt) case final card?)
          Positioned(
            top: fullTable ? 2 : null,
            bottom: fullTable ? null : 2,
            left: fullTable ? 6 : 5,
            right: fullTable ? 6 : 5,
            child: IgnorePointer(
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    child: Text(
                      'Arte: ${card.artist}'
                      '${art != null && partnerArt != null ? ' / ${partnerArt!.artist}' : ''}'
                      ' · ©Wizards',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.2,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    final card = art ?? partnerArt;
    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: MesaArtSwipe(
        open: artTools,
        onSwipe: toggleArtTools,
        panel: Material(
          color: scheme.surfaceContainerHighest,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _command(
                id: 'profile',
                label: 'Salvar perfil',
                icon: Icons.person_add_alt_1_rounded,
                action: openProfile,
              ),
              _command(
                id: 'background',
                label: 'Fundo',
                icon: Icons.wallpaper_outlined,
                action: openArt,
              ),
              _command(
                id: 'eliminate',
                label: 'Eliminar',
                icon: Icons.person_remove_outlined,
                action: !player.isEliminated ? eliminate : null,
              ),
              _command(
                id: 'partner',
                label: 'Parceiro',
                icon: Icons.group_outlined,
                action: openPartner,
              ),
            ],
          ),
        ),
        child: ColoredBox(
          color: surface,
          child: card == null
              ? layers(context, null)
              : MesaArtBackdrop(
                  art: card,
                  partner: art == null ? null : partnerArt,
                  extraDim: player.isEliminated,
                  builder: layers,
                ),
        ),
      ),
    );
  }

  Widget _command({
    required String id,
    required String label,
    required IconData icon,
    required VoidCallback? action,
  }) => Expanded(
    child: Tooltip(
      message: '$label · jogador $number',
      child: InkWell(
        key: ValueKey('mesa-seat-$id-$number'),
        onTap: action,
        child: Opacity(
          opacity: action == null ? .45 : 1,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 27),
                  const SizedBox(height: 4),
                  Text(label, maxLines: 1),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _controls(Color ink, int highest) => LayoutBuilder(
    builder: (context, bounds) {
      if (fullTable) return _lifeStage(context, bounds, ink, highest);
      final compact = bounds.maxWidth < 130 || bounds.maxHeight < 148;
      final detailHeight = math.min(45.0, bounds.maxHeight * .27);
      final markerHeight = math.min(44.0, bounds.maxHeight * .34);
      return Column(
        children: [
          SizedBox(
            height: detailHeight,
            child: SizedBox.expand(
              child: Tooltip(
                message: 'Detalhes do jogador $number',
                child: InkWell(
                  key: ValueKey('player-details-$number'),
                  onTap: openDetails,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          children: [
                            Text(
                              name ?? 'Jogador $number',
                              style: TextStyle(
                                color: ink,
                                fontSize: compact ? 12 : 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 3),
                            Icon(Icons.more_horiz, color: ink, size: 18),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _step(-1, ink, compact)),
                    Expanded(child: _step(1, ink, compact)),
                  ],
                ),
                IgnorePointer(
                  child: Center(
                    child: FractionallySizedBox(
                      widthFactor: player.isEliminated ? .66 : .55,
                      child: player.isEliminated
                          ? MesaZeroLifeCue(
                              seat: number,
                              life: player.life,
                              match: match,
                              lostToCommander: player.lostToCommander,
                            )
                          : Semantics(
                              label: 'Vida do jogador $number: ${player.life}',
                              excludeSemantics: true,
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '${player.life}',
                                  key: ValueKey('player-life-$number'),
                                  style: TextStyle(
                                    color: ink,
                                    fontSize: 150,
                                    height: 1,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: markerHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _marker(
                    id: 'poison',
                    label: 'Veneno',
                    tooltip: 'Veneno do jogador $number',
                    value: player.poison,
                    ink: ink,
                    open: openPoison,
                  ),
                ),
                Expanded(
                  child: _marker(
                    id: 'commander',
                    label: bounds.maxWidth < 160 ? 'Cmd.' : 'Comandante',
                    tooltip: 'Dano de comandante recebido pelo jogador $number',
                    value: highest,
                    valueLabel: '$highest de uma mesma origem',
                    ink: ink,
                    open: openCommander,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    },
  );

  Widget _lifeStage(
    BuildContext context,
    BoxConstraints bounds,
    Color ink,
    int highest,
  ) {
    final edgeHeight = math.min(44.0, bounds.maxHeight * .24);
    final compact = bounds.maxWidth < 190 || bounds.maxHeight < 150;
    final markerWidth = math.min(
      math.max(0.0, (bounds.maxWidth - 12) / 2),
      math.min(104.0, math.max(44.0, bounds.maxWidth * .21)),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _step(-1, ink, compact)),
            Expanded(child: _step(1, ink, compact)),
          ],
        ),
        IgnorePointer(
          child: Center(
            child: SizedBox(
              width: bounds.maxWidth * (player.isEliminated ? .69 : .55),
              height: bounds.maxHeight * (player.isEliminated ? .70 : .87),
              child: player.isEliminated
                  ? MesaZeroLifeCue(
                      seat: number,
                      life: player.life,
                      match: match,
                      lostToCommander: player.lostToCommander,
                    )
                  : Semantics(
                      label: 'Vida do jogador $number: ${player.life}',
                      excludeSemantics: true,
                      child: FittedBox(
                        child: Text(
                          '${player.life}',
                          key: ValueKey('player-life-$number'),
                          style: TextStyle(
                            color: ink,
                            fontSize: 160,
                            height: 1,
                            letterSpacing: -6,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
        if (name case final label?)
          Positioned(
            top: art != null || partnerArt != null
                ? MediaQuery.textScalerOf(context).scale(10) * 1.2 + 5
                : 3,
            left: bounds.maxWidth * .23,
            right: bounds.maxWidth * .23,
            child: IgnorePointer(
              child: Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: ink,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        Positioned(
          left: 6,
          right: 6,
          bottom: 3,
          height: edgeHeight,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: markerWidth,
                child: _marker(
                  id: 'poison',
                  label: 'Veneno',
                  tooltip: 'Veneno do jogador $number',
                  value: player.poison,
                  ink: ink,
                  open: openPoison,
                ),
              ),
              const Spacer(),
              SizedBox(
                width: markerWidth,
                child: _marker(
                  id: 'commander',
                  label: compact ? 'Cmd.' : 'Comandante',
                  tooltip: 'Dano de comandante recebido pelo jogador $number',
                  value: highest,
                  valueLabel: '$highest de uma mesma origem',
                  ink: ink,
                  open: openCommander,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _marker({
    required String id,
    required String label,
    required String tooltip,
    required int value,
    required Color ink,
    required VoidCallback open,
    String? valueLabel,
  }) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 3),
    child: Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        label: '$tooltip: ${valueLabel ?? value}',
        onTap: open,
        excludeSemantics: true,
        child: Material(
          color: ink.withValues(alpha: .11),
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('player-$id-$number'),
            onTap: open,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '$label $value',
                    style: TextStyle(
                      color: ink,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _step(int delta, Color color, bool compact) {
    final increase = delta > 0;
    final action = increase ? 'Somar' : 'Tirar';
    void tap() => change(delta);
    void longPress() => change(delta * 5);
    return Semantics(
      button: true,
      label: '$action 1 de vida do jogador $number',
      hint: 'Pressione e segure para ajustar de 5 em 5',
      onTap: tap,
      onLongPress: longPress,
      child: Listener(
        onPointerUp: (_) => stopHold(delta),
        onPointerCancel: (_) => stopHold(delta),
        child: GestureDetector(
          key: ValueKey('player-${increase ? "plus" : "minus"}-$number'),
          behavior: HitTestBehavior.opaque,
          onTap: tap,
          onLongPressStart: (_) => startHold(delta),
          onLongPressEnd: (_) => stopHold(delta),
          onLongPressCancel: () => stopHold(delta),
          excludeFromSemantics: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Align(
                alignment: Alignment(increase ? .85 : -.85, 0),
                child: FractionallySizedBox(
                  widthFactor: .47,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Icon(
                      increase ? Icons.add_rounded : Icons.remove_rounded,
                      size: fullTable
                          ? (compact ? 22 : 30)
                          : (compact ? 29 : 45),
                      color: fullTable ? color.withValues(alpha: .74) : color,
                    ),
                  ),
                ),
              ),
              if (lifeStreak case final streak? when (streak > 0) == increase)
                IgnorePointer(
                  child: Align(
                    alignment: Alignment(increase ? .85 : -.85, -.68),
                    child: FractionallySizedBox(
                      widthFactor: .65,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Semantics(
                          liveRegion: true,
                          label:
                              'Jogador $number: ajuste de vida ${streak > 0 ? '+' : '−'}${streak.abs()}',
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              child: Text(
                                '${streak > 0 ? '+' : '−'}${streak.abs()}',
                                key: ValueKey('player-life-streak-$number'),
                                style: TextStyle(
                                  color: color.computeLuminance() > .179
                                      ? const Color(0xff000000)
                                      : const Color(0xffffffff),
                                  fontWeight: FontWeight.w900,
                                  fontSize: compact ? 14 : 19,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailCounter extends StatelessWidget {
  const _DetailCounter({
    required this.label,
    required this.value,
    required this.decrease,
    required this.increase,
    this.detail,
  });

  final String label;
  final String? detail;
  final int value;
  final VoidCallback decrease;
  final VoidCallback increase;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label)),
      IconButton(
        tooltip:
            'Diminuir ${detail ?? label}${detail == null ? '' : ' · $label'}',
        onPressed: value > 0 ? decrease : null,
        icon: const Icon(Icons.remove_rounded),
      ),
      Text('$value', semanticsLabel: '$label: $value'),
      IconButton(
        tooltip:
            'Aumentar ${detail ?? label}${detail == null ? '' : ' · $label'}',
        onPressed: increase,
        icon: const Icon(Icons.add_rounded),
      ),
    ],
  );
}

class _MesaSettings extends StatefulWidget {
  const _MesaSettings({
    required this.count,
    required this.life,
    required this.layout,
    required this.facing,
    this.sessionActive = false,
  });
  final int count;
  final int life;
  final bool sessionActive;
  final String layout;
  final MesaFacing facing;

  @override
  State<_MesaSettings> createState() => _MesaSettingsState();
}

class _MesaSettingsState extends State<_MesaSettings> {
  late int _count = widget.count;
  late String _layout = widget.layout;
  late MesaFacing _facing = widget.facing;
  late final _life = TextEditingController(text: '${widget.life}');

  int? get _lifeValue {
    final value = int.tryParse(_life.text.trim());
    return value != null && value >= 1 && value <= 999 ? value : null;
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  void _finish(bool reset) => Navigator.pop(context, (
    count: _count,
    life: _lifeValue!,
    reset: reset,
    layout: mesaLayoutFor(_count, _layout).id,
    facing: _facing,
  ));

  Future<void> _pickLayout() async {
    final result = await showDialog<({String layout, MesaFacing facing})>(
      context: context,
      builder: (_) => _MesaLayoutPicker(
        count: _count,
        initialLayout: mesaLayoutFor(_count, _layout).id,
        initialFacing: _facing,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _layout = result.layout;
      _facing = result.facing;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Configurar mesa'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Jogadores'),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          children: [
            for (var count = 2; count <= 6; count++)
              ChoiceChip(
                label: Text('$count', semanticsLabel: '$count jogadores'),
                selected: count == _count,
                onSelected: widget.sessionActive
                    ? null
                    : (_) => setState(() => _count = count),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _life,
          enabled: !widget.sessionActive,
          onChanged: (_) => setState(() {}),
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Vida inicial',
            errorText: _lifeValue == null ? 'Digite de 1 a 999.' : null,
          ),
        ),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: _LayoutPreview(layout: mesaLayoutFor(_count, _layout)),
          title: const Text('Disposição dos jogadores'),
          subtitle: Text(mesaLayoutFor(_count, _layout).label),
          trailing: const Icon(Icons.chevron_right),
          onTap: _pickLayout,
        ),
        const SizedBox(height: 4),
        const Text(
          'No meio da partida, a vida inicial vale para novas cadeiras '
          'ou ao reiniciar. Cadeiras removidas saem da mesa.',
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      TextButton(
        onPressed: widget.sessionActive || _lifeValue == null
            ? null
            : () => _finish(true),
        child: const Text('Reiniciar mesa'),
      ),
      FilledButton(
        onPressed: _lifeValue == null ? null : () => _finish(false),
        child: const Text('Aplicar'),
      ),
    ],
  );
}

class _MesaLayoutPicker extends StatefulWidget {
  const _MesaLayoutPicker({
    required this.count,
    required this.initialLayout,
    required this.initialFacing,
  });
  final int count;
  final String initialLayout;
  final MesaFacing initialFacing;

  @override
  State<_MesaLayoutPicker> createState() => _MesaLayoutPickerState();
}

class _MesaLayoutPickerState extends State<_MesaLayoutPicker> {
  late String _layout = widget.initialLayout;
  late MesaFacing _facing = widget.initialFacing;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('Disposição · ${widget.count} jogadores'),
    content: SizedBox(
      width: 400,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Escolha o formato sem mudar a partida.'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final layout in mesaLayouts[widget.count]!)
                ChoiceChip(
                  key: ValueKey('mesa-layout-${layout.id}'),
                  selected: _layout == layout.id,
                  onSelected: (_) => setState(() => _layout = layout.id),
                  avatar: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _LayoutPreview(layout: layout),
                  ),
                  label: Text(layout.label),
                ),
            ],
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<MesaFacing>(
            initialValue: _facing,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Orientação dos números',
            ),
            items: [
              for (final option in MesaFacing.values)
                DropdownMenuItem(value: option, child: Text(option.label)),
            ],
            onChanged: (option) {
              if (option != null) setState(() => _facing = option);
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, (layout: _layout, facing: _facing)),
        child: const Text('Escolher disposição'),
      ),
    ],
  );
}

class _LayoutPreview extends StatelessWidget {
  const _LayoutPreview({required this.layout});
  final MesaLayout layout;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: 33,
      height: 26,
      child: Stack(
        children: [
          for (final seat in layout.seats)
            Positioned(
              left: seat.x * 33 + 1,
              top: seat.y * 26 + 1,
              width: seat.width * 33 - 2,
              height: seat.height * 26 - 2,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SeatNameDialog extends StatefulWidget {
  const _SeatNameDialog({
    required this.seat,
    this.name,
    required this.recentNames,
  });
  final int seat;
  final String? name;
  final List<String> recentNames;

  @override
  State<_SeatNameDialog> createState() => _SeatNameDialogState();
}

class _SeatNameDialogState extends State<_SeatNameDialog> {
  late final _name = TextEditingController(text: widget.name);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text('Nome do jogador ${widget.seat + 1}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: const ValueKey('mesa-player-name'),
          controller: _name,
          autofocus: true,
          maxLength: 40,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            labelText: 'Nome (opcional)',
            helperText: 'Deixe em branco para usar o número do jogador.',
            helperMaxLines: 2,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final name
                in widget.recentNames
                    .where(
                      (name) =>
                          mesaNameKey(name) != mesaNameKey(_name.text) &&
                          (mesaNameKey(_name.text) == null ||
                              mesaNameKey(name)!
                                  .startsWith(mesaNameKey(_name.text)!)),
                    )
                    .take(5))
              ActionChip(
                label: Text(name),
                onPressed: () => setState(() => _name.text = name),
              ),
          ],
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _name.text),
        child: const Text('Salvar nome'),
      ),
    ],
  );
}

class _ResultsSheet extends StatelessWidget {
  const _ResultsSheet({
    required this.entries,
    required this.finished,
    required this.sessionActive,
    required this.survivors,
    required this.winner,
    required this.commander,
    required this.onFinish,
    required this.onDelete,
    required this.onOpen,
    required this.onEdit,
    this.onExport,
    this.onImport,
    this.onCloud,
    this.backupNotice,
  });

  final List<MesaMatchResult> entries;
  final bool finished;
  final bool sessionActive;
  final int survivors;
  final String? winner, commander;
  final VoidCallback? onFinish;
  final ValueChanged<MesaMatchResult> onDelete, onOpen, onEdit;
  final VoidCallback? onExport, onImport, onCloud;
  final String? backupNotice;

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    heightFactor: .90,
    child: SafeArea(
      top: false,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        itemCount: entries.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Resultados das partidas',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                const Text(
                  'Resultados salvos neste dispositivo. A conta é opcional.',
                ),
                if (_supportsResultsBackup) ...[
                  Wrap(
                    spacing: 8,
                    children: [
                      TextButton.icon(
                        onPressed: onExport,
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('Exportar vitórias'),
                      ),
                      TextButton.icon(
                        onPressed: onImport,
                        icon: const Icon(Icons.upload_outlined),
                        label: const Text('Importar vitórias'),
                      ),
                      if (onCloud != null)
                        TextButton.icon(
                          onPressed: onCloud,
                          icon: const Icon(Icons.cloud_outlined),
                          label: const Text('Conta Miau'),
                        ),
                    ],
                  ),
                  if (backupNotice case final notice?)
                    Semantics(liveRegion: true, child: Text(notice)),
                ],
                const SizedBox(height: 12),
                if (finished)
                  const Text(
                    'Partida registrada. Reinicie a mesa para registrar outra.',
                  )
                else if (survivors > 1) ...[
                  const Text(
                    'O vencedor aparece aqui quando só um jogador não estiver eliminado.',
                  ),
                  if (sessionActive)
                    TextButton(
                      onPressed: onFinish,
                      child: const Text('Encerrar sem vencedor'),
                    ),
                ] else ...[
                  Text(
                    winner == null
                        ? 'Todos foram eliminados.'
                        : '$winner é o único jogador não eliminado.',
                  ),
                  if (winner != null)
                    Text('Comandante: ${commander ?? 'Sem fundo escolhido'}'),
                  FilledButton.icon(
                    onPressed: onFinish,
                    icon: const Icon(Icons.flag_outlined),
                    label: Text(
                      winner == null ? 'Registrar empate' : 'Registrar vitória',
                    ),
                  ),
                ],
                if (entries.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 14),
                    child: Text('Nenhum resultado registrado.'),
                  ),
                const SizedBox(height: 8),
              ],
            );
          }
          final entry = entries[index - 1];
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              entry.winnerSeat == null
                  ? Icons.handshake_outlined
                  : Icons.emoji_events_outlined,
            ),
            onTap: () => onOpen(entry),
            title: Text(_resultTitle(entry)),
            subtitle: Text(
              [
                _resultDate(entry.playedAt),
                if (entry.winnerSeat != null)
                  'Comandante: ${entry.winnerDeck ?? 'Sem fundo escolhido'}',
                if (entry.winnerSeat case final winnerSeat?)
                  if (entry.playerDeckChoices[winnerSeat] case final choice?)
                    'Deck: ${choice.label}',
                if (entry.startingName case final starter?) 'Começou: $starter',
                'Jogadores: ${entry.playerNames.join(', ')}',
                if (entry.session case final report?)
                  'Duração: ${mesaSessionTime(report.duration)}',
              ].join('\n'),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Editar resultado',
                  onPressed: () => onEdit(entry),
                  icon: const Icon(Icons.edit_outlined),
                ),
                IconButton(
                  tooltip: 'Apagar resultado',
                  onPressed: () => onDelete(entry),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

String _resultTitle(MesaMatchResult entry) => entry.winnerName != null
    ? '${entry.winnerName} ganhou'
    : entry.session?.endedEarly == true
    ? 'Encerrada sem vencedor'
    : 'Empate';

String _resultDate(DateTime instant) {
  final at = instant.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(at.day)}/${two(at.month)}/${at.year}'
      ' · ${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
}
