import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'card_image_clipboard.dart';
import 'mesa_card_art.dart';

class CommanderCatalogView extends StatefulWidget {
  const CommanderCatalogView({
    super.key,
    required this.initialSection,
    required this.catalog,
    required this.preview,
    required this.onBack,
    required this.onAddToDeck,
    this.openLiga,
  });

  final CommanderCatalogSection initialSection;
  final MesaArtSearch catalog;
  final Widget Function(MesaCardArt) preview;
  final VoidCallback onBack;
  final Future<void> Function(MesaCardArt) onAddToDeck;
  final Future<void> Function(MesaCardArt)? openLiga;

  @override
  State<CommanderCatalogView> createState() => _CommanderCatalogViewState();
}

class _CommanderCatalogViewState extends State<CommanderCatalogView> {
  static const _colors = <(String? code, String label)>[
    (null, 'Todas'),
    ('W', 'W'),
    ('U', 'U'),
    ('B', 'B'),
    ('R', 'R'),
    ('G', 'G'),
    ('C', 'Incolor'),
  ];

  static const _types = <(String? type, String label)>[
    (null, 'Todos'),
    ('creature', 'Criaturas'),
    ('instant', 'Instantâneas'),
    ('sorcery', 'Feitiços'),
    ('artifact', 'Artefatos'),
    ('enchantment', 'Encantamentos'),
    ('planeswalker', 'Planeswalkers'),
    ('land', 'Terrenos'),
  ];

  late CommanderCatalogSection _section = widget.initialSection;
  final _query = TextEditingController();
  final _scroll = ScrollController();
  String? _colorFilter;
  String? _typeFilter;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  List<MesaCardArt> _cards = const [];
  bool _hasMore = false;
  int? _totalCards;
  int _page = 1;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(CommanderCatalogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialSection != widget.initialSection) {
      _section = widget.initialSection;
      _colorFilter = null;
      _typeFilter = null;
      _query.clear();
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _generation++;
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _isRulesSection =>
      _section == CommanderCatalogSection.gameChangers ||
      _section == CommanderCatalogSection.banned;

  Future<void> _load({bool more = false}) async {
    if (more && (_loading || _loadingMore || !_hasMore)) return;
    final generation = more ? _generation : ++_generation;
    final nextPage = more ? _page + 1 : 1;
    setState(() {
      _error = null;
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _cards = const [];
        _hasMore = false;
        _totalCards = null;
        _page = 1;
      }
    });
    try {
      final result = await widget.catalog.commanderCatalog(
        _section,
        page: nextPage,
        colorFilter: _colorFilter,
        typeFilter: _section == CommanderCatalogSection.staples
            ? _typeFilter
            : null,
        query: _query.text,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        if (more) {
          final seen = _cards.map((c) => c.source).toSet();
          _cards = [
            ..._cards,
            ...result.cards.where((c) => seen.add(c.source)),
          ];
        } else {
          _cards = result.cards;
        }
        _hasMore = result.hasMore;
        _totalCards = result.totalCards;
        _page = nextPage;
      });
    } on MesaArtSearchProblem catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = error.message);
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = 'Não foi possível consultar o catálogo.');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  void _showCardDialog(MesaCardArt card) {
    final banned = _section == CommanderCatalogSection.banned;
    final gameChanger = _section == CommanderCatalogSection.gameChangers;
    showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final colors = theme.colorScheme;
        final oracleText = card.oracleMetadata?.text;
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 20,
          ),
          title: Text(card.name),
          scrollable: true,
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: (MediaQuery.sizeOf(dialogContext).height * .46)
                      .clamp(260.0, 420.0)
                      .toDouble(),
                  child: Center(
                    child: GestureDetector(
                      onTap: () => showHighResCardViewer(
                        dialogContext,
                        name: card.name,
                        url: (card.cardPreview ?? card.image).toString(),
                        subtitle: [
                          if (card.editionName case final edition?) edition,
                          if (card.typeLine case final type?) type,
                        ].join(' · '),
                      ),
                      child: CardArtFrame(
                        child: ResilientCardImage(
                          url: (card.cardPreview ?? card.image).toString(),
                          fit: BoxFit.contain,
                          frameBuilder: cardClipboardFrameBuilder,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.broken_image_outlined),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Toque na carta para ampliar em alta resolução',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                if (banned)
                  Text(
                    'Banida no formato Commander',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.error,
                      fontWeight: FontWeight.w700,
                    ),
                  )
                else if (gameChanger)
                  Text(
                    'Game Changer (Commander Brackets)',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                if (card.editionName != null || card.typeLine != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    [
                      if (card.editionName case final edition?) edition,
                      if (card.typeLine case final type?) type,
                    ].join(' · '),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                if (oracleText != null && oracleText.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(oracleText, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Fechar'),
            ),
            if (widget.openLiga != null)
              TextButton.icon(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  unawaited(widget.openLiga!(card));
                },
                icon: const Icon(Icons.open_in_new),
                label: const Text('LigaMagic'),
              ),
            if (!banned)
              FilledButton.icon(
                onPressed: () {
                  Navigator.pop(dialogContext);
                  unawaited(widget.onAddToDeck(card));
                },
                icon: const Icon(Icons.playlist_add),
                label: const Text('Adicionar ao deck'),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = _isRulesSection
        ? 'Game Changers e banidas'
        : 'Staples do Commander';
    final subtitle = switch (_section) {
      CommanderCatalogSection.staples =>
        'Cartas mais usadas no Magic/Commander por popularidade (EDHREC).',
      CommanderCatalogSection.gameChangers =>
        'Cartas classificadas como Game Changers no sistema de Brackets.',
      CommanderCatalogSection.banned =>
        'Cartas banidas oficialmente no formato Commander.',
    };

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: widget.onBack,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Meus decks'),
            ),
          ),
          Expanded(
            child: Material(
              type: MaterialType.transparency,
              clipBehavior: Clip.hardEdge,
              child: Scrollbar(
                controller: _scroll,
                thumbVisibility: true,
                child: CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(title, style: theme.textTheme.headlineSmall),
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            if (_isRulesSection) ...[
                              const SizedBox(height: 8),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    ChoiceChip(
                                      key: const Key(
                                        'commander-catalog-game-changers',
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      label: Text(
                                        _section ==
                                                    CommanderCatalogSection
                                                        .gameChangers &&
                                                _totalCards != null
                                            ? 'Game Changers ($_totalCards)'
                                            : 'Game Changers',
                                      ),
                                      selected:
                                          _section ==
                                          CommanderCatalogSection.gameChangers,
                                      onSelected: (_) {
                                        if (_section !=
                                            CommanderCatalogSection
                                                .gameChangers) {
                                          setState(
                                            () => _section =
                                                CommanderCatalogSection
                                                    .gameChangers,
                                          );
                                          unawaited(_load());
                                        }
                                      },
                                    ),
                                    const SizedBox(width: 8),
                                    ChoiceChip(
                                      key: const Key(
                                        'commander-catalog-banned',
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      label: Text(
                                        _section ==
                                                    CommanderCatalogSection
                                                        .banned &&
                                                _totalCards != null
                                            ? 'Banidas ($_totalCards)'
                                            : 'Banidas no Commander',
                                      ),
                                      selected:
                                          _section ==
                                          CommanderCatalogSection.banned,
                                      onSelected: (_) {
                                        if (_section !=
                                            CommanderCatalogSection.banned) {
                                          setState(
                                            () => _section =
                                                CommanderCatalogSection.banned,
                                          );
                                          unawaited(_load());
                                        }
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    key: const Key('commander-catalog-search'),
                                    controller: _query,
                                    textInputAction: TextInputAction.search,
                                    decoration: InputDecoration(
                                      isDense: true,
                                      labelText: 'Filtrar por nome',
                                      prefixIcon: const Icon(Icons.search),
                                      suffixIcon: _query.text.isEmpty
                                          ? null
                                          : IconButton(
                                              tooltip: 'Limpar filtro',
                                              icon: const Icon(Icons.close),
                                              onPressed: () {
                                                _query.clear();
                                                unawaited(_load());
                                              },
                                            ),
                                    ),
                                    onChanged: (_) => setState(() {}),
                                    onSubmitted: (_) => unawaited(_load()),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton(
                                  onPressed: _loading
                                      ? null
                                      : () => unawaited(_load()),
                                  child: const Text('Buscar'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                children: [
                                  for (final (code, label) in _colors) ...[
                                    ChoiceChip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text(label),
                                      selected: _colorFilter == code,
                                      onSelected: (_) {
                                        setState(() => _colorFilter = code);
                                        unawaited(_load());
                                      },
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  if (_section ==
                                      CommanderCatalogSection.staples) ...[
                                    const SizedBox(
                                      height: 20,
                                      child: VerticalDivider(width: 12),
                                    ),
                                    for (final (type, label) in _types) ...[
                                      ChoiceChip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(label),
                                        selected: _typeFilter == type,
                                        onSelected: (_) {
                                          setState(() => _typeFilter = type);
                                          unawaited(_load());
                                        },
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (_loading) const LinearProgressIndicator(),
                            if (_error case final error?) ...[
                              const SizedBox(height: 8),
                              Text(
                                error,
                                style: TextStyle(color: colors.error),
                              ),
                              TextButton.icon(
                                onPressed: () => unawaited(_load()),
                                icon: const Icon(Icons.refresh),
                                label: const Text('Tentar novamente'),
                              ),
                            ],
                            if (!_loading && _error == null && _cards.isEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 24),
                                child: Text(
                                  'Nenhuma carta encontrada para este filtro.',
                                  textAlign: TextAlign.center,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.only(right: 8),
                      sliver: SliverList.builder(
                        itemCount: _cards.length + (_hasMore ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index == _cards.length) {
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Center(
                                child: OutlinedButton.icon(
                                  key: const Key('commander-catalog-load-more'),
                                  onPressed: _loadingMore
                                      ? null
                                      : () => unawaited(_load(more: true)),
                                  icon: const Icon(Icons.expand_more),
                                  label: Text(
                                    _loadingMore ? 'Carregando…' : 'Ver mais',
                                  ),
                                ),
                              ),
                            );
                          }
                          final card = _cards[index];
                          final banned =
                              _section == CommanderCatalogSection.banned;
                          final badge = switch (_section) {
                            CommanderCatalogSection.staples => '#${index + 1}',
                            CommanderCatalogSection.gameChangers =>
                              'Game Changer',
                            CommanderCatalogSection.banned => 'Banida',
                          };
                          return ListTile(
                            key: ValueKey('commander-catalog-card-$index'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 4,
                            ),
                            leading: GestureDetector(
                              onTap: () => showHighResCardViewer(
                                context,
                                name: card.name,
                                url: (card.cardPreview ?? card.image)
                                    .toString(),
                                subtitle: [
                                  if (card.editionName case final edition?)
                                    edition,
                                  if (card.typeLine case final type?) type,
                                ].join(' · '),
                              ),
                              child: SizedBox(
                                width: 60,
                                height: 84,
                                child: CardArtFrame(
                                  child: widget.preview(card),
                                ),
                              ),
                            ),
                            title: Text(
                              card.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              [
                                badge,
                                if (card.editionName != null) card.editionName!,
                                if (card.typeLine != null) card.typeLine!,
                              ].join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: banned
                                ? null
                                : IconButton(
                                    tooltip: 'Adicionar ${card.name} a um deck',
                                    icon: const Icon(Icons.playlist_add),
                                    onPressed: () =>
                                        unawaited(widget.onAddToDeck(card)),
                                  ),
                            onTap: () => _showCardDialog(card),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
