import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'deck_library.dart';
import 'mesa_card_art.dart';
import 'mesa_recent_uses.dart';
import 'mesa_results.dart';

typedef MesaSessionSetup = ({
  int seats,
  List<String?> names,
  Map<int, MesaCardArt> art,
  Map<int, MesaCardArt> partners,
  Set<int> partnerSeats,
  Map<int, MesaDeckChoice> decks,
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
    this.results = const [],
    this.recent = const [],
  });

  final int seats;
  final List<String?> names;
  final MesaArtSearch search;
  final Map<int, MesaCardArt> art;
  final Map<int, MesaCardArt> partners;
  final Set<int> partnerSeats;
  final List<MesaMatchResult> results;
  final List<MesaRecentUse> recent;

  @override
  State<MesaSessionSetupDialog> createState() => _MesaSessionSetupDialogState();
}

class _MesaSessionSetupDialogState extends State<MesaSessionSetupDialog> {
  late int _seats = widget.seats;
  late final _names = List.generate(
    6,
    (seat) => TextEditingController(
      text: seat < widget.names.length ? widget.names[seat] : null,
    ),
  );
  late final _art = Map<int, MesaCardArt>.of(widget.art);
  late final _partners = Map<int, MesaCardArt>.of(widget.partners);
  late final _partnerSeats = Set<int>.of(widget.partnerSeats);
  final _decks = <int, MesaDeckChoice>{};

  List<String?> get _roster => [
    for (final name in _names.take(_seats)) name.text,
  ];

  Future<void> _selectDeck(int seat, {MesaDeckChoice? recent}) async {
    List<LocalDeck> decks;
    try {
      decks = await DeckLibrary.load();
      if (recent != null) {
        decks = decks.where((deck) => deck.id == recent.id).toList();
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Não foi possível abrir os decks.')),
      );
      return;
    }
    if (!mounted) return;
    final chosen = await showDialog<LocalDeck>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Escolher deck salvo'),
        children: [
          if (decks.every((deck) => deck.commander == null))
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('Nenhum deck salvo com comandante.'),
            ),
          for (final deck in decks)
            if (deck.commander != null)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, deck),
                child: Text('${deck.name} · ${deck.commander!.card.name}'),
              ),
        ],
      ),
    );
    if (!mounted || chosen == null || seat >= _seats) return;
    setState(() {
      _art[seat] = chosen.commander!.displayedArt;
      _partners.remove(seat);
      _partnerSeats.remove(seat);
      _decks[seat] = (id: chosen.id, label: chosen.name);
    });
  }

  void _selectRecent(int seat, MesaRecentUse use) {
    final profile = use.profile;
    setState(() {
      _decks.remove(seat);
      if (profile.art case final art?) {
        _art[seat] = art;
      } else {
        _art.remove(seat);
      }
      if (profile.partnerArt case final art?) {
        _partners[seat] = art;
      } else {
        _partners.remove(seat);
      }
      if (profile.hasPartner) {
        _partnerSeats.add(seat);
      } else {
        _partnerSeats.remove(seat);
      }
    });
  }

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
          _decks.remove(seat);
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
          _decks.remove(seat);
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

  Widget _recentDrawer(int seat) {
    final choices = mesaRecentUses(
      _names[seat].text,
      _roster,
      widget.results,
      widget.recent,
    );
    if (choices.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      // Keep the drawer associated with this slot and the confirmed name,
      // not with a different player when the text field changes.
      key: ValueKey((
        'mesa-session-recent',
        seat,
        mesaNameKey(_names[seat].text),
      )),
      initiallyExpanded: false,
      tilePadding: EdgeInsets.zero,
      title: Text('Decks anteriores (${choices.length})'),
      leading: const Icon(Icons.history),
      children: [
        for (final recent in choices)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(recent.label),
            subtitle: Text(
              recent.use?.profile.art != null ||
                      recent.use?.profile.partnerArt != null
                  ? 'Usar comandantes desta partida'
                  : 'Comandante de uma partida anterior',
            ),
            trailing: recent.use?.deck == null
                ? null
                : IconButton(
                    tooltip: 'Escolher este deck salvo',
                    icon: const Icon(Icons.style_outlined),
                    onPressed: () =>
                        _selectDeck(seat, recent: recent.use!.deck),
                  ),
            onTap:
                recent.use?.profile.art != null ||
                    recent.use?.profile.partnerArt != null
                ? () => _selectRecent(seat, recent.use!)
                : null,
          ),
      ],
    );
  }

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
            'Escolha os jogadores e os fundos. O D20 decide quem começa; toque na mesa para iniciar o cronômetro.',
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
              onChanged: (_) => setState(() => _decks.remove(seat)),
              maxLength: mesaPlayerNameLimit,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Nome do jogador ${seat + 1}',
                counterText: '',
              ),
            ),
            Wrap(
              spacing: 6,
              children: [
                for (final name
                    in mesaRecentNames(widget.results)
                        .where(
                          (name) =>
                              mesaNameKey(name) !=
                                  mesaNameKey(_names[seat].text) &&
                              (mesaNameKey(_names[seat].text) == null ||
                                  mesaNameKey(name)!.startsWith(
                                    mesaNameKey(_names[seat].text)!,
                                  )) &&
                              !_roster.any(
                                (other) =>
                                    mesaNameKey(other) == mesaNameKey(name),
                              ),
                        )
                        .take(5))
                  ActionChip(
                    label: Text(name),
                    onPressed: () => setState(() {
                      _names[seat].text = name;
                      _decks.remove(seat);
                    }),
                  ),
              ],
            ),
            _recentDrawer(seat),
            TextButton.icon(
              onPressed: () => _selectDeck(seat),
              icon: const Icon(Icons.style_outlined),
              label: Text(_decks[seat]?.label ?? 'Escolher deck salvo'),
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
          decks: _decks,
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

typedef MesaResultEdit = ({String? commander, LocalDeck? savedDeck});

class MesaResultEditDialog extends StatefulWidget {
  const MesaResultEditDialog({
    super.key,
    required this.result,
    required this.decks,
    required this.onSave,
    required this.previousDeckLabels,
  });

  final MesaMatchResult result;
  final List<LocalDeck> decks;
  final Future<bool> Function(Map<int, MesaResultEdit>) onSave;
  final Map<int, String> previousDeckLabels;

  @override
  State<MesaResultEditDialog> createState() => _MesaResultEditDialogState();
}

class _MesaResultEditDialogState extends State<MesaResultEditDialog> {
  late final _labels = [
    for (final name in widget.result.playerDecks)
      TextEditingController(text: name),
  ];
  final _changed = <int>{};
  final _choices = <int, LocalDeck>{};
  bool _saving = false;
  bool _failed = false;

  Future<void> _choose(int seat) async {
    final deck = await showDialog<LocalDeck>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Escolher deck salvo'),
        children: [
          for (final deck in widget.decks)
            if (deck.commander != null)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, deck),
                child: Text('${deck.name} · ${deck.commander!.card.name}'),
              ),
        ],
      ),
    );
    if (!mounted || deck == null) return;
    setState(() {
      _choices[seat] = deck;
      _labels[seat].text = deck.commander!.card.name;
      _changed.add(seat);
    });
  }

  Future<void> _save() async {
    if (_saving || _changed.isEmpty) return;
    setState(() {
      _saving = true;
      _failed = false;
    });
    var saved = false;
    try {
      saved = await widget.onSave({
        for (final seat in _changed)
          seat: (
            commander: normalizeMesaDeckName(_labels[seat].text),
            savedDeck: _choices[seat],
          ),
      });
    } catch (_) {
      saved = false;
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _failed = !saved;
    });
    if (saved) Navigator.pop(context, true);
  }

  @override
  void dispose() {
    for (final label in _labels) {
      label.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      scrollable: true,
      title: const Text('Editar resultado'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Corrija somente o deck ou comandante. O resultado da partida não será alterado.',
            ),
            for (final (seat, name) in widget.result.playerNames.indexed) ...[
              const SizedBox(height: 12),
              Text(name, style: Theme.of(context).textTheme.titleMedium),
              TextField(
                key: ValueKey('mesa-edit-result-deck-$seat'),
                controller: _labels[seat],
                enabled: !_saving,
                maxLength: mesaDeckNameLimit,
                decoration: const InputDecoration(
                  labelText: 'Comandante ou nome do deck',
                  counterText: '',
                ),
                onChanged: (_) => setState(() {
                  _changed.add(seat);
                  _choices.remove(seat);
                }),
              ),
              if (_choices[seat] case final chosen?)
                Text('Deck: ${chosen.name}')
              else if (!_changed.contains(seat) &&
                  widget.previousDeckLabels[seat] != null)
                Text('Deck: ${widget.previousDeckLabels[seat]}'),
              if (widget.decks.any((deck) => deck.commander != null))
                TextButton.icon(
                  key: ValueKey('mesa-edit-result-select-$seat'),
                  onPressed: _saving ? null : () => _choose(seat),
                  icon: const Icon(Icons.style_outlined),
                  label: const Text('Escolher deck salvo'),
                ),
            ],
            if (_saving) const LinearProgressIndicator(),
            if (_failed)
              const Text(
                'Não foi possível confirmar a gravação. Reabra o histórico e confira o resultado.',
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving || _changed.isEmpty ? null : _save,
          child: const Text('Salvar correção'),
        ),
      ],
    ),
  );
}

class MesaSessionReportPage extends StatefulWidget {
  const MesaSessionReportPage({super.key, required this.result, this.onEdit});

  final MesaMatchResult result;
  final Future<MesaMatchResult?> Function(MesaMatchResult)? onEdit;

  @override
  State<MesaSessionReportPage> createState() => _MesaSessionReportPageState();
}

class _MesaSessionReportPageState extends State<MesaSessionReportPage> {
  late MesaMatchResult result = widget.result;

  Future<void> _edit() async {
    final updated = await widget.onEdit?.call(result);
    if (mounted && updated != null) setState(() => result = updated);
  }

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
      appBar: AppBar(
        title: const Text('Relatório da partida'),
        actions: [
          if (widget.onEdit != null)
            IconButton(
              tooltip: 'Editar resultado',
              onPressed: _edit,
              icon: const Icon(Icons.edit_outlined),
            ),
        ],
      ),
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
          if (result.startingName case final starter?)
            Text('Começou: $starter'),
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
                result.deckDisplay(seat) ?? 'Sem comandante registrado',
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
    final place =
        result.session?.places[seat] ?? (seat == result.winnerSeat ? 1 : null);
    final name = result.playerNames[seat];
    return place == null ? 'Sem colocação · $name' : '$placeº · $name';
  }

  String _date(DateTime at) {
    final date = at.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year}'
        ' · ${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  }
}
