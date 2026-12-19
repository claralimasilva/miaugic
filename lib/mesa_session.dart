import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'mesa_card_art.dart';
import 'mesa_results.dart';

typedef MesaSessionSetup = ({
  int seats,
  List<String?> names,
  Map<int, MesaCardArt> art,
  Map<int, MesaCardArt> partners,
  Set<int> partnerSeats,
});

class MesaSessionSetupDialog extends StatefulWidget {
  const MesaSessionSetupDialog({
    super.key,
    required this.seats,
    required this.names,
    required this.search,
    required this.art,
    required this.partners,
    required this.partnerSeats,
  });

  final int seats;
  final List<String?> names;
  final MesaArtSearch search;
  final Map<int, MesaCardArt> art;
  final Map<int, MesaCardArt> partners;
  final Set<int> partnerSeats;

  @override
  State<MesaSessionSetupDialog> createState() => _MesaSessionSetupDialogState();
}

class _MesaSessionSetupDialogState extends State<MesaSessionSetupDialog> {
  late var _seats = widget.seats;
  late final _names = List.generate(
    6,
    (seat) => TextEditingController(
      text: seat < widget.names.length ? widget.names[seat] : null,
    ),
  );
  late final _art = Map<int, MesaCardArt>.of(widget.art);
  late final _partners = Map<int, MesaCardArt>.of(widget.partners);
  late final _partnerSeats = Set<int>.of(widget.partnerSeats);

  @override
  void dispose() {
    for (final name in _names) {
      name.dispose();
    }
    super.dispose();
  }

  Future<void> _selectArt(int initialSeat) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => MesaArtSheet(
      search: widget.search,
      seats: _seats,
      selected: _art,
      partners: _partners,
      partnerSeats: _partnerSeats,
      initialSeat: initialSeat,
      onPartnerToggle: (seat, active) {
        if (!mounted) return;
        setState(() {
          if (active) {
            _partnerSeats.add(seat);
          } else {
            _partnerSeats.remove(seat);
          }
        });
      },
      onSelection: (seat, partner, art) {
        if (!mounted) return;
        setState(() {
          final target = partner ? _partners : _art;
          if (art == null) {
            target.remove(seat);
          } else {
            target[seat] = art;
          }
        });
      },
    ),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Preparar partida'),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Escolha os jogadores e os fundos. O cronômetro só começa ao confirmar.',
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              for (var count = 2; count <= 6; count++)
                ChoiceChip(
                  label: Text('$count', semanticsLabel: '$count jogadores'),
                  selected: count == _seats,
                  onSelected: (_) => setState(() => _seats = count),
                ),
            ],
          ),
          for (var seat = 0; seat < _seats; seat++) ...[
            const SizedBox(height: 8),
            TextField(
              key: ValueKey('mesa-session-name-$seat'),
              controller: _names[seat],
              maxLength: mesaPlayerNameLimit,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Nome do jogador ${seat + 1}',
                counterText: '',
              ),
            ),
            ListTile(
              key: ValueKey('mesa-session-art-$seat'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.image_outlined),
              title: Text('Fundo do jogador ${seat + 1}'),
              subtitle: Text(_art[seat]?.name ?? 'Sem fundo escolhido'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _selectArt(seat),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop<MesaSessionSetup>(context, (
          seats: _seats,
          names: [
            for (final name in _names) normalizeMesaPlayerName(name.text),
          ],
          art: _art,
          partners: _partners,
          partnerSeats: _partnerSeats,
        )),
        child: const Text('Começar agora'),
      ),
    ],
  );
}

String mesaSessionTime(Duration time) {
  final seconds = time.isNegative ? 0 : time.inSeconds;
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(seconds ~/ 3600)}:${two(seconds ~/ 60 % 60)}:${two(seconds % 60)}';
}

class MesaSessionClock extends StatefulWidget {
  const MesaSessionClock({super.key, required this.startedAt});

  final DateTime startedAt;

  @override
  State<MesaSessionClock> createState() => _MesaSessionClockState();
}

class _MesaSessionClockState extends State<MesaSessionClock> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
    mesaSessionTime(DateTime.now().difference(widget.startedAt)),
    semanticsLabel: 'Tempo de partida',
  );
}

class MesaSessionReportPage extends StatelessWidget {
  const MesaSessionReportPage({super.key, required this.result});

  final MesaMatchResult result;

  @override
  Widget build(BuildContext context) {
    final report = result.session;
    final theme = Theme.of(context);
    final seats = List.generate(result.playerNames.length, (seat) => seat);
    seats.sort((a, b) {
      final places = report?.places;
      final first = places?[a] ?? (a == result.winnerSeat ? 1 : 7);
      final second = places?[b] ?? (b == result.winnerSeat ? 1 : 7);
      final rank = first.compareTo(second);
      return rank == 0 ? a.compareTo(b) : rank;
    });
    final winner = result.winnerName;
    return Scaffold(
      appBar: AppBar(title: const Text('Relatório da partida')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            winner != null
                ? '$winner ganhou'
                : report?.endedEarly == true
                ? 'Encerrada sem vencedor'
                : 'Empate',
            style: theme.textTheme.headlineSmall,
          ),
          if (report != null) ...[
            Text('Duração: ${mesaSessionTime(report.duration)}'),
            Text('Início: ${_date(report.startedAt)}'),
            Text('Fim: ${_date(report.endedAt)}'),
          ] else ...[
            Text(_date(result.playedAt)),
            const Text('Este resultado antigo não tem registro de sessão.'),
          ],
          const SizedBox(height: 16),
          Text('Classificação', style: theme.textTheme.titleLarge),
          for (final seat in seats)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                seat == result.winnerSeat ? Icons.emoji_events : Icons.person,
              ),
              title: Text(_participant(seat)),
              subtitle: Text(
                result.playerDecks[seat] ?? 'Sem comandante registrado',
              ),
            ),
          if (report != null) ...[
            const SizedBox(height: 16),
            Text('Jogadas registradas', style: theme.textTheme.titleLarge),
            if (report.historyTruncated)
              const Text('O relatório guarda as jogadas mais recentes.'),
            if (report.moves.isEmpty)
              const Text('Nenhuma jogada registrada durante a sessão.'),
            for (final move in report.moves)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(move.title),
                subtitle: Text('${move.description}\n${_date(move.at)}'),
              ),
          ],
        ],
      ),
    );
  }

  String _participant(int seat) {
    final place = result.session?.places[seat] ??
        (seat == result.winnerSeat ? 1 : null);
    final name = result.playerNames[seat];
    return place == null ? 'Sem colocação · $name' : '${place}º · $name';
  }

  String _date(DateTime at) {
    final date = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year}'
        ' · ${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  }
}
