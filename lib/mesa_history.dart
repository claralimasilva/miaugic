import 'package:material_ui/material_ui.dart';

enum MesaHistoryKind { life, poison, commander, settings, newGame, restored }

/// An action records the affected seat, not the person tapping the device.
class MesaHistoryEntry {
  const MesaHistoryEntry({
    required this.kind,
    required this.at,
    this.player,
    this.attacker,
    this.playerName,
    this.attackerName,
    this.commanderPartner = false,
    this.before,
    this.after,
    this.lifeBefore,
    this.lifeAfter,
    this.reversal = false,
  });

  factory MesaHistoryEntry.fromJson(Object? raw) {
    final map = raw as Map<String, dynamic>;
    return MesaHistoryEntry(
      kind: MesaHistoryKind.values.byName(map['kind'] as String),
      at: DateTime.parse(map['at'] as String),
      player: map['player'] as int?,
      attacker: map['attacker'] as int?,
      playerName: map['playerName'] as String?,
      attackerName: map['attackerName'] as String?,
      commanderPartner: map['commanderPartner'] == true,
      before: map['before'] as int?,
      after: map['after'] as int?,
      lifeBefore: map['lifeBefore'] as int?,
      lifeAfter: map['lifeAfter'] as int?,
      reversal: map['reversal'] as bool? ?? false,
    );
  }

  final MesaHistoryKind kind;
  final DateTime at;
  final int? player, attacker, before, after, lifeBefore, lifeAfter;
  final bool commanderPartner, reversal;
  final String? playerName, attackerName;

  Map<String, Object> toJson() => {
    'kind': kind.name,
    'at': at.toUtc().toIso8601String(),
    if (player != null) 'player': player!,
    if (attacker != null) 'attacker': attacker!,
    if (playerName != null) 'playerName': playerName!,
    if (attackerName != null) 'attackerName': attackerName!,
    if (commanderPartner) 'commanderPartner': true,
    if (before != null) 'before': before!,
    if (after != null) 'after': after!,
    if (lifeBefore != null) 'lifeBefore': lifeBefore!,
    if (lifeAfter != null) 'lifeAfter': lifeAfter!,
    if (reversal) 'reversal': true,
  };

  MesaHistoryEntry reversedAt(DateTime time) => MesaHistoryEntry(
    kind: kind,
    at: time,
    player: player,
    attacker: attacker,
    playerName: playerName,
    attackerName: attackerName,
    commanderPartner: commanderPartner,
    before: after,
    after: before,
    lifeBefore: lifeAfter,
    lifeAfter: lifeBefore,
    reversal: true,
  );

  String get title {
    final playerLabel = playerName ?? 'Jogador $player';
    final from = attackerName == null
        ? 'do jogador $attacker'
        : 'de $attackerName';
    final label = switch (kind) {
      MesaHistoryKind.life => '$playerLabel · Vida',
      MesaHistoryKind.poison => '$playerLabel · Veneno',
      MesaHistoryKind.commander =>
        commanderPartner
            ? '$playerLabel · Parceiro $from'
            : '$playerLabel · Comandante $from',
      MesaHistoryKind.settings => 'Configuração da mesa',
      MesaHistoryKind.newGame => 'Nova partida',
      MesaHistoryKind.restored => 'Jogada anterior restaurada',
    };
    return reversal ? 'Desfeito: $label' : label;
  }

  String get description {
    final values = '$before → $after';
    final life = '$lifeBefore → $lifeAfter';
    return switch (kind) {
      MesaHistoryKind.life ||
      MesaHistoryKind.poison => '$values (${_delta(before, after)})',
      MesaHistoryKind.commander =>
        'Dano: $values (${_delta(before, after)}) · Vida: $life',
      MesaHistoryKind.settings ||
      MesaHistoryKind.newGame => 'Jogadores: $values · Vida inicial: $life',
      MesaHistoryKind.restored => 'Esse registro é de antes do histórico.',
    };
  }

  static String _delta(int? before, int? after) {
    final delta = (after ?? 0) - (before ?? 0);
    return delta > 0 ? '+$delta' : '$delta';
  }
}

class MesaHistory {
  static const limit = 1000;
  final _entries = <MesaHistoryEntry>[];
  bool _truncated = false;

  int get length => _entries.length;
  bool get truncated => _truncated;
  List<MesaHistoryEntry> get newestFirst => _entries.reversed.toList();

  void clear() {
    _entries.clear();
    _truncated = false;
  }

  void add(MesaHistoryEntry entry) {
    if (_entries.length >= limit) {
      _entries.removeAt(0);
      _truncated = true;
    }
    _entries.add(entry);
  }

  void restore(Object? data, {required bool truncated}) {
    _entries.clear();
    _truncated = truncated;
    if (data is! List) return;
    final start = data.length > limit ? data.length - limit : 0;
    if (start > 0) _truncated = true;
    for (final raw in data.skip(start)) {
      try {
        add(MesaHistoryEntry.fromJson(raw));
      } on Object {
        _truncated = true;
      }
    }
  }

  List<Map<String, Object>> toJson() =>
      _entries.map((entry) => entry.toJson()).toList();
}

class MiaugicMesaHistorySheet extends StatelessWidget {
  const MiaugicMesaHistorySheet({
    super.key,
    required this.entries,
    required this.truncated,
  });

  final List<MesaHistoryEntry> entries;
  final bool truncated;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FractionallySizedBox(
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
                  Text('Histórico da mesa', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 4),
                  const Text(
                    'Registro neste dispositivo. Mostra qual jogador foi afetado, não quem tocou no botão.',
                  ),
                  if (truncated)
                    const Text(
                      'Alguns registros antigos não estão disponíveis.',
                    ),
                  if (entries.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 18),
                      child: Text('Ainda não há alterações registradas.'),
                    ),
                  const SizedBox(height: 8),
                ],
              );
            }
            final entry = entries[index - 1];
            final time = entry.at.toLocal();
            String two(int n) => n.toString().padLeft(2, '0');
            final when =
                '${two(time.day)}/${two(time.month)} '
                '· ${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
            return Column(
              children: [
                if (entry.kind == MesaHistoryKind.newGame) const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    entry.reversal
                        ? Icons.undo_rounded
                        : switch (entry.kind) {
                            MesaHistoryKind.life => Icons.favorite_outline,
                            MesaHistoryKind.poison => Icons.science_outlined,
                            MesaHistoryKind.commander => Icons.shield_outlined,
                            MesaHistoryKind.newGame => Icons.flag_outlined,
                            _ => Icons.tune_rounded,
                          },
                  ),
                  title: Text(entry.title),
                  subtitle: Text('${entry.description}\n$when'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
