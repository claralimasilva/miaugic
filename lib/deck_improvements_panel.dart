import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'card_functional_roles.dart';
import 'deck_analysis.dart';
import 'deck_improvements.dart';
import 'deck_library.dart';
import 'deck_ptax.dart';
import 'deck_recommendation_plan.dart';
import 'mesa_card_art.dart';

typedef ImprovementPreview = Widget Function(MesaCardArt card);

String _usd(int? cents) {
  if (cents == null) return 'Sem preço USD informado';
  return 'US\$ ${cents ~/ 100},${(cents % 100).toString().padLeft(2, '0')}';
}

String _roles(MesaCardArt card) {
  if (card.typeLine != null && isLandCard({'type_line': card.typeLine})) {
    return 'Terreno';
  }
  final roles = estimatedRoles(card);
  if (roles == null) return 'Função: sem dados';
  if (roles.isEmpty) return 'Função: nenhuma identificada';
  return roles.map(deckAnalysisRoleLabel).join(' · ');
}

// Bounded, page-local cache. Ignore cosmetic edits (notes, art, names) but
// invalidate when any fact used for recommendations changes.
String _recommendationFingerprint(LocalDeck deck) {
  List<Object?> row(DeckCard item) => [
    item.id,
    item.key,
    item.quantity,
    item.manualRoles,
    item.card.typeLine,
    item.card.oracleMetadata?.toJson(),
    item.card.analysisMetadata?.toJson(),
  ];
  return jsonEncode([
    deck.commanderRowId,
    deck.partnerRowId,
    deck.cards.map(row).toList(),
    deck.sideboard.map(row).toList(),
  ]);
}

class _ImprovementSnapshot {
  const _ImprovementSnapshot({
    required this.fingerprint,
    required this.selection,
    required this.limitPrice,
    required this.budget,
    required this.brl,
    required this.manualRate,
    required this.commander,
    required this.loaded,
    required this.page,
    required this.hasMore,
    required this.searched,
    required this.error,
  });

  final String fingerprint, selection, budget, manualRate;
  final bool brl;
  final String? error;
  final bool limitPrice, hasMore, searched;
  final MesaCardArt? commander;
  final List<MesaImprovementCard> loaded;
  final int page;
}

class DeckImprovementCache {
  final _entries = <String, _ImprovementSnapshot>{};
  final _pending = <String, Future<MesaImprovementPage>>{};

  _ImprovementSnapshot? _read(String id) => _entries[id];

  void _write(String id, _ImprovementSnapshot snapshot) {
    _entries.remove(id);
    _entries[id] = snapshot;
    if (_entries.length > 8) _entries.remove(_entries.keys.first);
  }

  Future<MesaImprovementPage> fetch(
    String key,
    Future<MesaImprovementPage> Function() request,
  ) async {
    if (_pending[key] case final existing?) return existing;
    final future = request();
    _pending[key] = future;
    try {
      return await future;
    } finally {
      _pending.remove(key);
    }
  }
}

Future<MesaCardArt?> showDeckImprovements(
  BuildContext context,
  LocalDeck deck, {
  required MesaArtSearch catalog,
  required ImprovementPreview preview,
  ValueChanged<MesaCardArt>? onConsidering,
  ValueChanged<MesaCardArt>? onReplace,
  Future<void> Function(MesaCardArt)? openLiga,
  Future<void> Function(BuildContext, MesaCardArt)? openArt,
  Future<void> Function()? copyEdhrec,
  Future<void> Function()? openEdhrec,
  DeckImprovementCache? cache,
  int Function(MesaCardArt)? binderAvailable,
}) => showDialog<MesaCardArt>(
  context: context,
  builder: (_) => _ImprovementDialog(
    deck: deck,
    catalog: catalog,
    preview: preview,
    onConsidering: onConsidering,
    onReplace: onReplace,
    openLiga: openLiga,
    openArt: openArt,
    copyEdhrec: copyEdhrec,
    openEdhrec: openEdhrec,
    cache: cache,
    binderAvailable: binderAvailable,
  ),
);

class _ImprovementDialog extends StatefulWidget {
  const _ImprovementDialog({
    required this.deck,
    required this.catalog,
    required this.preview,
    this.onConsidering,
    this.onReplace,
    this.openLiga,
    this.openArt,
    this.copyEdhrec,
    this.openEdhrec,
    this.cache,
    this.binderAvailable,
  });
  final LocalDeck deck;
  final MesaArtSearch catalog;
  final ImprovementPreview preview;
  final ValueChanged<MesaCardArt>? onConsidering;
  final ValueChanged<MesaCardArt>? onReplace;
  final Future<void> Function(MesaCardArt)? openLiga;
  final Future<void> Function(BuildContext, MesaCardArt)? openArt;
  final Future<void> Function()? copyEdhrec, openEdhrec;
  final DeckImprovementCache? cache;
  final int Function(MesaCardArt)? binderAvailable;

  @override
  State<_ImprovementDialog> createState() => _ImprovementDialogState();
}

class _ImprovementDialogState extends State<_ImprovementDialog> {
  late MesaCardArt? _commander;
  late DeckRecommendationPlan _plan;
  String _selection = 'recommended';
  bool _busy = false;
  bool _searched = false;
  bool _hasMore = false;
  int _page = 0;
  String? _error;
  bool _limitPrice = false;
  bool _brl = false;
  bool _loadingRate = false;
  DeckPtaxQuote? _quote;
  final _budget = TextEditingController();
  final _manualRate = TextEditingController();
  final _loaded = <MesaImprovementCard>[];
  late final _fingerprint = _recommendationFingerprint(widget.deck);

  @override
  void initState() {
    super.initState();
    _commander = widget.deck.commander?.card;
    final cached = widget.cache?._read(widget.deck.id);
    final sameDeck = cached?.fingerprint == _fingerprint;
    if (cached != null && sameDeck && cached.commander != null) {
      _commander = cached.commander;
    }
    _plan = planDeckRecommendations(
      widget.deck,
      confirmedCommander: _commander,
    );
    if (cached != null) {
      _selection = cached.selection;
      if (_selection != 'recommended' &&
          _selection != 'all' &&
          !_plan.cues.any((item) => item.cue.name == _selection)) {
        _selection = 'recommended';
      }
      _limitPrice = cached.limitPrice;
      _budget.text = cached.budget;
      _brl = cached.brl;
      _manualRate.text = cached.manualRate;
      if (sameDeck && _selection == cached.selection) {
        _loaded.addAll(cached.loaded);
        _page = cached.page;
        _hasMore = cached.hasMore;
        _searched = cached.searched;
        _error = cached.error;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (_limitPrice && _brl) await _refreshRate();
      if (mounted && !_searched && _error == null) _fetch(restart: true);
    });
  }

  void _remember() {
    // A very long manually paginated result remains visible in this dialog,
    // but do not retain it indefinitely across decks.
    final retain = _loaded.length <= 1000;
    widget.cache?._write(
      widget.deck.id,
      _ImprovementSnapshot(
        fingerprint: _fingerprint,
        selection: _selection,
        limitPrice: _limitPrice,
        budget: _budget.text,
        brl: _brl,
        manualRate: _manualRate.text,
        commander: _commander,
        loaded: retain ? List.unmodifiable(_loaded) : const [],
        page: retain ? _page : 0,
        hasMore: retain && _hasMore,
        searched: retain && _searched,
        error: _error,
      ),
    );
  }

  @override
  void dispose() {
    _remember();
    _budget.dispose();
    _manualRate.dispose();
    super.dispose();
  }

  bool get _manualEntered => _manualRate.text.trim().isNotEmpty;
  int? get _rate => !_limitPrice || !_brl
      ? null
      : _manualEntered
      ? parseDeckExchangeRate(_manualRate.text)
      : _quote?.isCurrent(DateTime.now()) == true
      ? _quote!.rate
      : null;
  int? get _budgetCents =>
      parseScryfallUsdCents(_budget.text.trim().replaceAll(',', '.'));
  int? get _maximum {
    final cents = _budgetCents;
    if (!_limitPrice || cents == null) return null;
    if (!_brl) return cents;
    final rate = _rate;
    return rate == null ? null : brlBudgetToUsdCents(cents, rate);
  }

  bool get _invalidPrice =>
      _limitPrice && _budget.text.trim().isNotEmpty && _maximum == null;

  Future<void> _refreshRate() async {
    if (!_brl || !_limitPrice || _manualEntered || _loadingRate) return;
    setState(() => _loadingRate = true);
    final quote = await DeckPtaxRate.shared.refresh();
    if (!mounted) return;
    setState(() {
      _quote = quote;
      _loadingRate = false;
    });
  }

  String _priceLabel(int? cents) {
    final rate = _rate;
    if (!_brl || rate == null || cents == null) return _usd(cents);
    final brl =
        ((BigInt.from(cents) * BigInt.from(rate) + BigInt.from(5000)) ~/
                BigInt.from(10000))
            .toInt();
    return '${_usd(cents)} · ≈ R\$ ${brl ~/ 100},${(brl % 100).toString().padLeft(2, '0')}';
  }

  List<String>? get _colors => _commander?.analysisMetadata?.colorIdentity;
  bool get _identified => hasConfirmedDeckIdentities(widget.deck);
  DeckRecommendationQuery? get _query {
    if (_selection == 'recommended') return _plan.recommendedQuery();
    if (_selection == 'all') return _plan.query();
    for (final item in _plan.cues) {
      if (item.cue.name == _selection) return _plan.query(item.cue);
    }
    return null;
  }

  bool get _ready => _plan.canSearch && _query != null;

  Future<void> _refreshCommander() async {
    final old = _commander;
    if (old == null || old.oracleId == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final results = await widget.catalog.search(
        old.catalogName,
        catalog: true,
        includeOracleText: true,
      );
      MesaCardArt? confirmed;
      for (final card in results) {
        if (card.oracleId == old.oracleId &&
            card.analysisMetadata?.colorIdentity != null) {
          confirmed = card;
          break;
        }
      }
      if (!mounted) return;
      if (confirmed == null) {
        setState(
          () => _error = 'Identidade de cor não confirmada pelo catálogo.',
        );
      } else {
        final card = confirmed;
        setState(() {
          _commander = card;
          _plan = planDeckRecommendations(
            widget.deck,
            confirmedCommander: card,
          );
          if (_selection != 'all' &&
              !_plan.cues.any((item) => item.cue.name == _selection)) {
            _selection = 'recommended';
          }
          _resetResults();
        });
      }
    } on MesaArtSearchProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível consultar o comandante.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted && _ready && !_searched) _fetch(restart: true);
  }

  void _resetResults() {
    _loaded.clear();
    _page = 0;
    _hasMore = false;
    _searched = false;
    _error = null;
  }

  Future<void> _fetch({required bool restart, bool refresh = false}) async {
    if (_busy || !_ready || _invalidPrice || (!restart && !_hasMore)) return;
    FocusScope.of(context).unfocus();
    final query = _query!;
    final colors = _colors!;
    setState(() {
      if (restart) _resetResults();
      _busy = true;
      _error = null;
    });
    final next = _page + 1;
    try {
      Future<MesaImprovementPage> request() => widget.catalog.improvementPage(
        commanderColors: colors,
        cues: query.cues,
        page: next,
        refresh: refresh,
      );
      final key = jsonEncode([
        widget.deck.id,
        _fingerprint,
        query.cacheKey,
        next,
      ]);
      final page = await (widget.cache?.fetch(key, request) ?? request());
      if (!mounted) return;
      setState(() {
        _page = next;
        _searched = true;
        _hasMore = page.hasMore;
        _loaded.addAll(page.cards);
      });
    } on MesaArtSearchProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível carregar esta página.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _details(MesaImprovementCard item) async {
    final card = item.card;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasMenu =
        (widget.openArt != null && card.oracleId != null) ||
        widget.openLiga != null;
    final canConsider = widget.onConsidering != null;
    final canReplace =
        widget.onReplace != null &&
        replacementCards(widget.deck, card).isNotEmpty;
    final confirmed = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        titlePadding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        title: Row(
          children: [
            Expanded(
              child: Text(
                card.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (hasMenu)
              PopupMenuButton<String>(
                key: const Key('deck-improvement-detail-menu'),
                tooltip: 'Mais opções da carta',
                icon: const Icon(Icons.more_vert),
                onSelected: (value) {
                  if (value == 'art') {
                    widget.openArt?.call(dialogContext, card);
                  } else if (value == 'liga') {
                    widget.openLiga?.call(card);
                  }
                },
                itemBuilder: (_) => [
                  if (widget.openArt != null && card.oracleId != null)
                    const PopupMenuItem<String>(
                      key: Key('deck-improvement-art'),
                      value: 'art',
                      child: Row(
                        children: [
                          Icon(Icons.image_outlined),
                          SizedBox(width: 12),
                          Expanded(child: Text('Outras artes')),
                        ],
                      ),
                    ),
                  if (widget.openLiga != null)
                    const PopupMenuItem<String>(
                      key: Key('deck-improvement-liga'),
                      value: 'liga',
                      child: Row(
                        children: [
                          Icon(Icons.local_offer_outlined),
                          SizedBox(width: 12),
                          Expanded(child: Text('Ver na LigaMagic')),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: SizedBox(height: 256, child: widget.preview(card))),
            const SizedBox(height: 6),
            if (card.typeLine != null)
              Text(
                card.typeLine!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            Text(
              _roles(card),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
            if ((widget.binderAvailable?.call(card) ?? 0) > 0)
              Text(
                'Na coleção: ${widget.binderAvailable!(card)}',
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            const SizedBox(height: 6),
            Text(
              '${_priceLabel(item.usdCents)} · Scryfall (não foil)',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            Text(
              'Cotação indicativa desta edição, não preço MYP Cards/LigaMagic em reais.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            if (canConsider || canReplace) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  if (canConsider)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () =>
                          Navigator.pop(dialogContext, 'considering'),
                      child: const Text('Guardar para avaliar'),
                    ),
                  if (canReplace)
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => Navigator.pop(dialogContext, 'replace'),
                      child: const Text('Escolher troca'),
                    ),
                ],
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'deck'),
            child: const Text('Adicionar ao deck'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (confirmed == 'considering') {
      widget.onConsidering?.call(card);
      Navigator.pop(context);
    } else if (confirmed == 'replace') {
      widget.onReplace?.call(card);
      Navigator.pop(context);
    } else if (confirmed == 'deck') {
      Navigator.pop(context, card);
    }
  }

  @override
  Widget build(BuildContext context) {
    final commander = _commander;
    final results = !_ready || _invalidPrice
        ? const <MesaImprovementCard>[]
        : _plan.matches(
            query: _query!,
            candidates: _loaded,
            maximumUsdCents: _maximum,
          );
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(title: const Text('Melhorias do deck')),
        body: SafeArea(
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.all(16),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (commander == null)
                        const Text(
                          'Defina um comandante para buscar melhorias.',
                        )
                      else ...[
                        Text(
                          'Comandante: ${commander.name}',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const Text(
                          'Sugestões por texto, função e identidade de cor. '
                          'A ordem do catálogo é popularidade global, não sinergia '
                          'com este comandante medida pelo EDHREC.',
                        ),
                        if (!_identified)
                          const Text(
                            'Há cartas sem identidade confirmada. '
                            'Não é possível garantir sugestões sem duplicatas. '
                            'Importe a lista em um novo deck com IDs confirmados, '
                            'sem apagar ou substituir este original.',
                          ),
                        if (_identified && _colors == null)
                          OutlinedButton(
                            onPressed: _busy ? null : _refreshCommander,
                            child: const Text('Consultar dados do comandante'),
                          ),
                        if (_colors != null) ...[
                          Text(
                            'Identidade: ${_colors!.isEmpty ? "incolor" : _colors!.join(", ")}',
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Comandante e lacunas',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          DropdownButtonFormField<String>(
                            key: ValueKey(
                              'deck-improvement-category-$_selection',
                            ),
                            initialValue: _selection,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Mecânica ou função',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: 'recommended',
                                child: Text(
                                  'Recomendadas para este deck',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const DropdownMenuItem(
                                value: 'all',
                                child: Text('Todas as categorias'),
                              ),
                              for (final item in _plan.cues)
                                DropdownMenuItem(
                                  value: item.cue.name,
                                  child: Text(
                                    item.cue.label,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: !_plan.canSearch || _busy
                                ? null
                                : (choice) {
                                    if (choice != null &&
                                        choice != _selection) {
                                      setState(() {
                                        _selection = choice;
                                        _resetResults();
                                      });
                                      _fetch(restart: true);
                                    }
                                  },
                          ),
                          if (_selection == 'recommended') ...[
                            if (_query == null)
                              const Text(
                                'Sem evidência suficiente. Escolha Todas as categorias ou uma função.',
                              )
                            else
                              for (final item in _plan.cues.where(
                                (item) => _query!.cues.contains(item.cue),
                              ))
                                Text(
                                  '${item.cue.label}: ${item.coverage.active.copies} cópias no deck ativo'
                                  '${item.coverage.active.unknown > 0 ? " · ${item.coverage.active.unknown} sem dados" : ""}',
                                ),
                            const Text(
                              'Categorias sugeridas por funções e dados locais, sem nota de sinergia.',
                            ),
                          ],
                          const SizedBox(height: 8),
                          CheckboxListTile(
                            key: const Key('deck-improvement-limit-price'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Limitar preço'),
                            value: _limitPrice,
                            onChanged: (checked) {
                              setState(() => _limitPrice = checked == true);
                              _refreshRate();
                            },
                          ),
                          if (_limitPrice) ...[
                            Wrap(
                              spacing: 8,
                              children: [
                                ChoiceChip(
                                  label: const Text('USD'),
                                  selected: !_brl,
                                  onSelected: (_) =>
                                      setState(() => _brl = false),
                                ),
                                ChoiceChip(
                                  label: const Text('R\$ (estimativa)'),
                                  selected: _brl,
                                  onSelected: (_) {
                                    setState(() => _brl = true);
                                    _refreshRate();
                                  },
                                ),
                              ],
                            ),
                            if (_brl) ...[
                              TextField(
                                key: const Key('deck-improvement-manual-rate'),
                                controller: _manualRate,
                                maxLength: 10,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: InputDecoration(
                                  labelText:
                                      'Taxa manual BRL por USD (opcional)',
                                  errorText: _manualEntered && _rate == null
                                      ? 'Taxa inválida'
                                      : null,
                                ),
                                onChanged: (_) {
                                  setState(() {});
                                  if (!_manualEntered) _refreshRate();
                                },
                              ),
                              Text(
                                _manualEntered && _rate != null
                                    ? 'Cotação manual: R\$ ${formatDeckRate(_rate!)} por US\$ 1.'
                                    : _loadingRate
                                    ? 'Consultando a PTAX do Banco Central…'
                                    : _rate != null && !_manualEntered
                                    ? 'PTAX venda · ${_quote!.date} · R\$ ${formatDeckRate(_quote!.rate)} por US\$ 1.'
                                    : 'PTAX indisponível. Informe uma taxa manual para estimar o teto.',
                              ),
                              const Text(
                                'Conversão indicativa do preço internacional Scryfall; não é cotação de loja brasileira.',
                              ),
                            ],
                            TextField(
                              key: const Key('deck-improvement-price'),
                              controller: _budget,
                              maxLength: 14,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: InputDecoration(
                                labelText: _brl
                                    ? 'Preço máximo (R\$, opcional)'
                                    : 'Preço máximo (USD, opcional)',
                                errorText: _invalidPrice
                                    ? (_brl && _rate == null
                                          ? 'Cotação indisponível'
                                          : 'Valor inválido')
                                    : null,
                                helperText: 'Filtro local das cotações Scryfall, por edição.',
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                            if (_maximum != null)
                              const Text(
                                'Cartas sem cotação ficam fora do filtro de preço.',
                              ),
                          ],
                          FilledButton.icon(
                            onPressed: !_ready || _busy || _invalidPrice
                                ? null
                                : () => _fetch(restart: true, refresh: true),
                            icon: const Icon(Icons.refresh),
                            label: Text(
                              _searched
                                  ? 'Atualizar recomendações'
                                  : 'Buscar melhorias',
                            ),
                          ),
                          if (_searched)
                            Text(
                              '${results.length} sugestões das $_page páginas consultadas.',
                            ),
                        ],
                      ],
                      if (widget.copyEdhrec != null ||
                          widget.openEdhrec != null) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            if (widget.copyEdhrec != null)
                              OutlinedButton.icon(
                                onPressed: widget.copyEdhrec,
                                icon: const Icon(Icons.content_copy),
                                label: const Text('Copiar lista para EDHREC'),
                              ),
                            if (widget.openEdhrec != null)
                              TextButton.icon(
                                onPressed: widget.openEdhrec,
                                icon: const Icon(Icons.open_in_new),
                                label: const Text('Abrir EDHREC Recs'),
                              ),
                          ],
                        ),
                        const Text(
                          'Informe o comandante e cole a lista principal manualmente. O aplicativo não envia o deck ao EDHREC.',
                        ),
                      ],
                      if (_busy) const LinearProgressIndicator(),
                      if (_error != null) Text(_error!),
                      if (_searched && !_busy && results.isEmpty)
                        const Text(
                          'Nenhuma carta nova atende aos filtros nas páginas consultadas.',
                        ),
                    ],
                  ),
                ),
              ),
              SliverList(
                delegate: SliverChildBuilderDelegate((_, index) {
                  final item = results[index];
                  final card = item.card;
                  final available = widget.binderAvailable?.call(card) ?? 0;
                  return ListTile(
                    key: ValueKey('deck-improvement-${card.oracleId}'),
                    leading: SizedBox(
                      width: 48,
                      height: 68,
                      child: widget.preview(card),
                    ),
                    title: Text(card.name),
                    subtitle: Text(
                      '${_roles(card)}\n${_priceLabel(item.usdCents)}'
                      '${available > 0 ? '\nNa coleção: $available' : ''}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: _busy ? null : () => _details(item),
                  );
                }, childCount: results.length),
              ),
              if (_hasMore)
                SliverPadding(
                  padding: const EdgeInsets.all(16),
                  sliver: SliverToBoxAdapter(
                    child: OutlinedButton(
                      onPressed: _busy || _invalidPrice
                          ? null
                          : () => _fetch(restart: false),
                      child: const Text('Carregar mais'),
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

/// First choose the outgoing row, then compare both images before committing.
Future<String?> confirmDeckReplacement(
  BuildContext context,
  LocalDeck deck,
  MesaCardArt incoming, {
  required ImprovementPreview preview,
  Future<void> Function(MesaCardArt)? openLiga,
}) async {
  final rows = replacementCards(deck, incoming)
    ..sort(
      (a, b) => a.card.name.toLowerCase().compareTo(b.card.name.toLowerCase()),
    );
  final outgoing = await showDialog<DeckCard>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      titlePadding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      title: const Text('Escolher carta para trocar'),
      content: SizedBox(
        width: 460,
        height: 340,
        child: rows.isEmpty
            ? const Text('Não há carta principal disponível para substituição.')
            : _ReplaceableCardsList(
                rows: rows,
                preview: preview,
                onSelect: (row) => Navigator.pop(dialogContext, row),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancelar'),
        ),
      ],
    ),
  );
  if (!context.mounted || outgoing == null) return null;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Confirmar troca de uma carta'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _ReplacementPreview(
                  label: 'Sai',
                  card: outgoing.displayedArt,
                  preview: preview,
                  openLiga: openLiga,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _ReplacementPreview(
                  label: 'Entra',
                  card: incoming,
                  preview: preview,
                  openLiga: openLiga,
                ),
              ),
            ],
          ),
          Text('O deck continuará com ${deck.count} cartas.'),
          const Text('Comandante e reserva não serão alterados.'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Confirmar troca'),
        ),
      ],
    ),
  );
  return confirmed == true ? outgoing.id : null;
}

class _ReplacementPreview extends StatelessWidget {
  const _ReplacementPreview({
    required this.label,
    required this.card,
    required this.preview,
    this.openLiga,
  });
  final String label;
  final MesaCardArt card;
  final ImprovementPreview preview;
  final Future<void> Function(MesaCardArt)? openLiga;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Text(label, style: Theme.of(context).textTheme.titleMedium),
      SizedBox(height: 175, child: preview(card)),
      Text(card.name, textAlign: TextAlign.center),
      if (openLiga != null)
        TextButton(
          onPressed: () => openLiga!(card),
          child: const Text('Ver na LigaMagic', textAlign: TextAlign.center),
        ),
    ],
  );
}

class _ReplaceableCardsList extends StatefulWidget {
  const _ReplaceableCardsList({
    required this.rows,
    required this.preview,
    required this.onSelect,
  });
  final List<DeckCard> rows;
  final ImprovementPreview preview;
  final ValueChanged<DeckCard> onSelect;

  @override
  State<_ReplaceableCardsList> createState() => _ReplaceableCardsListState();
}

class _ReplaceableCardsListState extends State<_ReplaceableCardsList> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scrollable = widget.rows.length > 4;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (scrollable)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              'Deslize para ver mais cartas',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        Expanded(
          child: Material(
            type: MaterialType.transparency,
            clipBehavior: Clip.hardEdge,
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: scrollable,
              child: ListView.builder(
                controller: _scroll,
                padding: EdgeInsets.only(right: scrollable ? 8 : 0),
                itemCount: widget.rows.length,
                itemBuilder: (_, index) {
                  final row = widget.rows[index];
                  return ListTile(
                    key: ValueKey('deck-replace-${row.id}'),
                    leading: SizedBox(
                      width: 44,
                      child: widget.preview(row.displayedArt),
                    ),
                    title: Text(row.card.name),
                    subtitle: Text('Retirar 1 de ${row.quantity} cópias'),
                    onTap: () => widget.onSelect(row),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}
