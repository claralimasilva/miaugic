import 'package:material_ui/material_ui.dart';

import 'card_functional_roles.dart';
import 'deck_analysis.dart';
import 'deck_library.dart';
import 'deck_improvements.dart';
import 'deck_role_guide.dart';

typedef DeckAnalysisOpenCard = Future<void> Function(DeckAnalysisEntry entry);
typedef DeckAnalysisComplete = Future<LocalDeck?> Function(LocalDeck deck);

Future<void> showDeckAnalysis(
  BuildContext context,
  LocalDeck deck, {
  DeckAnalysisOpenCard? openCard,
  DeckAnalysisComplete? complete,
}) async {
  final entry = await showDialog<DeckAnalysisEntry>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Análise · ${deck.name}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: DeckAnalysisPanel(
            deck: deck,
            complete: complete,
            openCard: openCard == null
                ? null
                : (entry) async {
                    if (dialogContext.mounted) {
                      Navigator.pop(dialogContext, entry);
                    }
                  },
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Fechar'),
        ),
      ],
    ),
  );
  if (context.mounted && entry != null && openCard != null) {
    await openCard(entry);
  }
}

/// Shared by the deck's functional summary and the full analysis so counts
/// and card identity have exactly the same interpretation.
Future<DeckAnalysisEntry?> showDeckAnalysisRoleCards(
  BuildContext context,
  String role,
  DeckAnalysisSummary summary, {
  bool selectable = true,
}) {
  final entries = [...?summary.roleCards[role]]
    ..sort((a, b) {
      final comparison = a.row.card.name.toLowerCase().compareTo(
        b.row.card.name.toLowerCase(),
      );
      return comparison != 0 ? comparison : a.row.id.compareTo(b.row.id);
    });
  return showDialog<DeckAnalysisEntry>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('${deckAnalysisRoleLabel(role)} · função estimada'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${summary.roleCount(role)} cópias nesta seção.'),
              for (final entry in entries)
                ListTile(
                  key: ValueKey('analysis-role-$role-${entry.row.id}'),
                  title: Text(entry.row.card.name),
                  subtitle: Text(deckAnalysisAreaLabels[entry.area]!),
                  trailing: Text('×${entry.quantity}'),
                  onTap: selectable
                      ? () => Navigator.pop(dialogContext, entry)
                      : null,
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Fechar'),
        ),
      ],
    ),
  );
}

enum _Scope { active, main, commander, reserve }

const _scopeLabels = {
  _Scope.active: 'Deck ativo',
  _Scope.main: 'Principal',
  _Scope.commander: 'Comandante',
  _Scope.reserve: 'Reserva',
};

String _decimal(double value, {int? places}) {
  if (places != null) {
    return value.toStringAsFixed(places).replaceAll('.', ',');
  }
  return value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toString().replaceAll('.', ',');
}

const _manaColors = {
  DeckAnalysisColor.white: Color(0xffa58d60),
  DeckAnalysisColor.blue: Color(0xff397fae),
  DeckAnalysisColor.black: Color(0xff58505f),
  DeckAnalysisColor.red: Color(0xffbb565b),
  DeckAnalysisColor.green: Color(0xff4b8861),
  DeckAnalysisColor.colorless: Color(0xff888888),
  DeckAnalysisColor.multicolor: Color(0xffbb8a33),
  DeckAnalysisColor.unknown: Color(0xffad83ad),
};

class DeckAnalysisPanel extends StatefulWidget {
  const DeckAnalysisPanel({
    super.key,
    required this.deck,
    this.openCard,
    this.complete,
  });

  final LocalDeck deck;
  final DeckAnalysisOpenCard? openCard;
  final DeckAnalysisComplete? complete;

  @override
  State<DeckAnalysisPanel> createState() => _DeckAnalysisPanelState();
}

class _DeckAnalysisPanelState extends State<DeckAnalysisPanel> {
  _Scope _scope = _Scope.active;
  late LocalDeck _deck = widget.deck;
  bool _completing = false;
  String? _completionMessage;

  @override
  void didUpdateWidget(covariant DeckAnalysisPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.deck, widget.deck)) _deck = widget.deck;
  }

  Future<void> _complete() async {
    setState(() {
      _completing = true;
      _completionMessage = null;
    });
    try {
      final next = await widget.complete!(_deck);
      if (!mounted) return;
      setState(() {
        if (next != null) _deck = next;
        _completionMessage = next == null
            ? 'Não foi possível confirmar mais dados agora.'
            : 'Dados confirmados e salvos no deck.';
      });
    } finally {
      if (mounted) setState(() => _completing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = analyzeDeck(_deck);
    final missing = [
      ..._deck.cards,
      ..._deck.sideboard,
    ].where((row) => row.card.needsAnalysisMetadata).length;
    final summary = switch (_scope) {
      _Scope.active => result.active,
      _Scope.main => result.main,
      _Scope.commander => result.commander,
      _Scope.reserve => result.reserve,
    };
    final theme = Theme.of(context);
    final identity = _deck.commanderColorIdentity;
    const identityLabels = {
      'W': 'Branco',
      'U': 'Azul',
      'B': 'Preto',
      'R': 'Vermelho',
      'G': 'Verde',
    };
    final identityLabel = identity == null
        ? 'indisponível'
        : identity.isEmpty
        ? 'incolor'
        : identity.map((color) => identityLabels[color]!).join(', ');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${result.active.total} cartas no deck ativo',
          style: theme.textTheme.titleMedium,
        ),
        if (_deck.commander != null &&
            result.active.total != recommendedCommanderDeckSize)
          Text(
            'Commander exige $recommendedCommanderDeckSize cartas no deck ativo. '
            'Este rascunho pode ser editado e salvo.',
            key: const Key('deck-commander-size-warning'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        const SizedBox(height: 4),
        Text(
          'Principal: ${result.main.total} · Comandante: '
          '${result.commander.total} · Reserva: ${result.reserve.total}',
        ),
        if (_deck.commander != null)
          Text(
            _deck.commanders.length == 1
                ? 'Identidade de cor do comandante: $identityLabel'
                : 'Identidade de cor dos comandantes: $identityLabel',
          ),
        if (missing > 0) ...[
          Text('$missing cartas distintas ainda têm dados incompletos.'),
          if (widget.complete != null)
            OutlinedButton.icon(
              onPressed: _completing ? null : _complete,
              icon: const Icon(Icons.refresh),
              label: const Text('Completar dados das cartas (até 75)'),
            ),
        ],
        if (_completing) const LinearProgressIndicator(),
        if (_completionMessage != null) Text(_completionMessage!),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final scope in _Scope.values)
              ChoiceChip(
                label: Text(_scopeLabels[scope]!),
                selected: scope == _scope,
                onSelected: (selected) {
                  if (selected) setState(() => _scope = scope);
                },
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (summary.total == 0)
          const Text('Nenhuma carta nesta seção.')
        else ...[
          _Heading('Curva de mana', theme),
          Text(
            summary.meanMana == null
                ? 'Mana média: indisponível'
                : 'Mana média: ${_decimal(summary.meanMana!, places: 2)}',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            '${summary.knownNonlandMana} cópias não terreno com valor de mana '
            'confirmado · ${summary.lands} terrenos excluídos',
          ),
          if (summary.unknownMana > 0)
            Text(
              '${summary.unknownMana} cópias sem valor de mana ou tipo '
              'confirmado. Não entram na média.',
            ),
          if (summary.curve.isEmpty)
            const Text(
              'Não há valores de mana suficientes nesta seção. '
              'Cartas antigas podem não ter esses dados salvos.',
            )
          else ...[
            const SizedBox(height: 8),
            const Text('Cópias por valor de mana e cor da carta'),
            for (final bin in summary.curve)
              _ManaBar(bin: bin, max: _maxMana(summary)),
          ],
          const SizedBox(height: 16),
          _Heading('Cores das cartas', theme),
          const Text(
            'Cada cópia entra em uma categoria. Cores da carta, não '
            'identidade de cor nem mana produzida.',
          ),
          for (final color in DeckAnalysisColor.values)
            if (summary.colors[color] case final count?)
              _MetricBar(
                label: deckAnalysisColorLabels[color]!,
                count: count,
                total: summary.total,
                color: _manaColors[color],
              ),
          const SizedBox(height: 16),
          _Heading('Tipos de carta', theme),
          const Text(
            'Tipo da face da frente; tipos combinados contam como uma '
            'categoria.',
          ),
          for (final entry in summary.types.entries)
            _MetricBar(
              label: entry.key,
              count: entry.value,
              total: summary.total,
            ),
          const SizedBox(height: 16),
          _Heading('Funções estimadas', theme),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => showDeckRoleGuide(context),
              icon: const Icon(Icons.info_outline),
              label: const Text('Como as funções são estimadas'),
            ),
          ),
          const Text(
            'Uma carta pode ter várias funções. Toque para ver as cartas '
            'e quantidades desta seção.',
          ),
          if (summary.unknownRoles > 0)
            Text('${summary.unknownRoles} cópias sem dados suficientes.'),
          if (summary.noEstimatedRole > 0)
            Text('${summary.noEstimatedRole} cópias sem função identificada.'),
          for (final role in cardDisplayRoleKeys)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton(
                key: ValueKey('deck-analysis-role-$role'),
                onPressed: summary.roleCount(role) == 0
                    ? null
                    : () => _showRoleCards(context, role, summary),
                child: Row(
                  children: [
                    Expanded(child: Text(deckAnalysisRoleLabel(role))),
                    const SizedBox(width: 8),
                    Text('${summary.roleCount(role)}'),
                    if (summary.roleCount(role) > 0)
                      const Icon(Icons.chevron_right),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }

  Future<void> _showRoleCards(
    BuildContext context,
    String role,
    DeckAnalysisSummary summary,
  ) async {
    final entry = await showDeckAnalysisRoleCards(
      context,
      role,
      summary,
      selectable: widget.openCard != null,
    );
    if (!mounted || entry == null) return;
    await widget.openCard?.call(entry);
  }
}

int _maxMana(DeckAnalysisSummary summary) => summary.curve.fold(
  1,
  (max, bin) => bin.quantity > max ? bin.quantity : max,
);

class _Heading extends StatelessWidget {
  const _Heading(this.label, this.theme);

  final String label;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(label, style: theme.textTheme.titleMedium),
  );
}

class _MetricBar extends StatelessWidget {
  const _MetricBar({
    required this.label,
    required this.count,
    required this.total,
    this.color,
  });

  final String label;
  final int count, total;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$label: $count'),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: count / total,
            color: color ?? scheme.primary,
            backgroundColor: scheme.surfaceContainerHighest,
            minHeight: 8,
          ),
        ],
      ),
    );
  }
}

class _ManaBar extends StatelessWidget {
  const _ManaBar({required this.bin, required this.max});

  final DeckManaBin bin;
  final int max;

  @override
  Widget build(BuildContext context) {
    final background = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Mana ${_decimal(bin.manaValue)}: ${bin.quantity} cópias'),
          const SizedBox(height: 4),
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: SizedBox(
                height: 12,
                child: Row(
                  children: [
                    for (final color in DeckAnalysisColor.values)
                      if (bin.counts[color] case final count?)
                        Expanded(
                          flex: count,
                          child: ColoredBox(color: _manaColors[color]!),
                        ),
                    if (bin.quantity < max)
                      Expanded(
                        flex: max - bin.quantity,
                        child: ColoredBox(color: background),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            DeckAnalysisColor.values
                .where(bin.counts.containsKey)
                .map(
                  (color) =>
                      '${deckAnalysisColorLabels[color]}: ${bin.counts[color]}',
                )
                .join(' · '),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
