import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'card_favorites.dart';
import 'card_image_clipboard.dart';
import 'card_scanner.dart';
import 'decks_page.dart' show showStandaloneCardArt;
import 'cards_inline_guide.dart';
import 'mesa_card_art.dart';
import 'mesa_ligamagic.dart';
import 'price_history.dart';
import 'myp_cards_popup.dart';

class MiaugicCardsPage extends StatefulWidget {
  const MiaugicCardsPage({
    super.key,
    this.search,
    this.active = true,
    this.captureCard,
    this.ligaPrice,
    this.authorizePrices,
    this.priceScope,
    this.priceHistoryAccess,
    this.setSymbol,
    this.onUseInDeck,
    required this.open,
  });

  final MesaArtSearch? search;
  final bool active;
  final Future<List<String>?> Function()? captureCard;
  final LigaPriceLookup? ligaPrice;
  final Future<bool> Function()? authorizePrices;
  final ValueListenable<Object>? Function()? priceScope;
  final ({String key, DateTime expiresAt})? Function()? priceHistoryAccess;
  final Widget? Function(String editionCode)? setSymbol;
  final Future<bool> Function(Uri) open;
  final Future<void> Function(MesaCardArt)? onUseInDeck;

  @override
  State<MiaugicCardsPage> createState() => _MiaugicCardsPageState();
}

class _MiaugicCardsPageState extends State<MiaugicCardsPage> {
  final _query = TextEditingController();
  late final _catalog = widget.search ?? MesaArtSearch();
  bool _busy = false;
  bool _scanBusy = false;
  bool _deckActionBusy = false;
  int _scanEpoch = 0;
  String? _error;
  List<MesaCardArt>? _cards;
  Future<List<MesaCardArt>>? _catalogSearch;
  int _generation = 0;
  bool _allowed = false;
  bool _denied = false;
  List<String> _suggestions = const [];
  Timer? _suggestDebounce;
  bool _suggesting = false;
  bool _showFavorites = false;
  bool _favoriteBusy = true;
  bool _favoriteLoadFailed = false;
  FavoriteCardType? _favoriteType;
  List<MesaCardArt> _favorites = const [];
  ValueListenable<Object>? _scope;
  final _loadingPrices = <String>{};
  final _failedPrices = <String>{};
  final _prices = <String, CardsGuidePrice>{};
  final _history = <String, List<PriceSample>>{};
  final _historyLoading = <String>{};
  final _historySaveFailed = <String>{};

  String? _historyKey;
  Timer? _historyExpiry;

  /// The provider exposes only local, cached pilot readiness. No history
  /// access may call authorization or price endpoints.
  ({String key, DateTime expiresAt})? _historyAccess() {
    if (!mounted ||
        !_allowed ||
        _denied ||
        _scope == null ||
        widget.ligaPrice == null) {
      return null;
    }
    final access = widget.priceHistoryAccess?.call();
    if (access == null ||
        !PriceHistory.validScope(access.key) ||
        !access.expiresAt.isAfter(DateTime.now())) {
      return null;
    }
    return access;
  }

  void _clearHistory() {
    _historyExpiry?.cancel();
    _historyExpiry = null;
    _historyKey = null;
    _history.clear();
    _historyLoading.clear();
    _historySaveFailed.clear();
  }

  void _enableHistory() {
    final access = _historyAccess();
    if (access == null) return;
    if (_historyKey != access.key) _clearHistory();
    _historyKey = access.key;
    _historyExpiry?.cancel();
    _historyExpiry = Timer(access.expiresAt.difference(DateTime.now()), () {
      if (mounted) setState(_invalidate);
    });
  }

  String? _currentHistoryKey() {
    final access = _historyAccess();
    return access != null && _historyKey == access.key ? access.key : null;
  }

  bool _stillHistoryAllowed(int generation, Object? scope, String key) =>
      mounted &&
      generation == _generation &&
      identical(scope, _scope?.value) &&
      _currentHistoryKey() == key;

  Future<void> _loadHistory(String name) async {
    final key = _currentHistoryKey();
    if (key == null ||
        _history.containsKey(name) ||
        !_historyLoading.add(name)) {
      return;
    }
    final generation = _generation;
    final scope = _scope?.value;
    bool allowed() => _stillHistoryAllowed(generation, scope, key);
    try {
      final list = await PriceHistory.load(key, name, stillAllowed: allowed);
      if (!allowed()) return;
      setState(
        () => _history[name] = PriceHistory.compact([
          ...list,
          ...?_history[name],
        ]),
      );
    } catch (_) {
      if (allowed()) setState(() => _history.putIfAbsent(name, () => []));
    } finally {
      if (allowed()) _historyLoading.remove(name);
    }
  }

  void _invalidate() {
    _generation++;
    _busy = false;
    _allowed = false;
    _denied = false;
    _suggestions = const [];
    _suggesting = false;
    _loadingPrices.clear();
    _failedPrices.clear();
    _prices.clear();
    _clearHistory();
  }

  void _scopeChanged() {
    if (!mounted) return;
    _invalidate();
    scheduleMicrotask(() {
      if (mounted) setState(() {});
    });
  }

  void _watchScope() {
    final scope = widget.priceScope?.call();
    if (identical(_scope, scope)) return;
    _scope?.removeListener(_scopeChanged);
    _scope = scope;
    _scope?.addListener(_scopeChanged);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadFavorites());
  }

  Future<void> _loadFavorites() async {
    try {
      final cards = await CardFavorites.load();
      if (mounted) setState(() => _favorites = cards);
    } catch (_) {
      if (mounted) setState(() => _favoriteLoadFailed = true);
    } finally {
      if (mounted) setState(() => _favoriteBusy = false);
    }
  }

  bool _isFavorite(MesaCardArt card) =>
      _favorites.any((item) => favoriteCardKey(item) == favoriteCardKey(card));

  Future<void> _toggleFavorite(MesaCardArt card) async {
    if (_favoriteBusy || _favoriteLoadFailed) return;
    final key = favoriteCardKey(card);
    final exists = _isFavorite(card);
    if (!exists && _favorites.length >= CardFavorites.capacity) {
      _favoriteMessage('Remova um favorito antes de salvar outra carta.');
      return;
    }
    // Cartas can retain Oracle text in memory for adding directly to a deck.
    // Keep new favorites as compact as the previous favorite contract; do not
    // rewrite or strip any already stored favorite.
    final favorite = exists
        ? null
        : MesaCardArt.fromJson(card.toJson()..remove('oracleMetadata'));
    if (!exists && favorite == null) {
      _favoriteMessage('Não foi possível salvar este favorito.');
      return;
    }
    final next = [
      for (final item in _favorites)
        if (favoriteCardKey(item) != key) item,
      if (favorite != null) favorite,
    ];
    setState(() => _favoriteBusy = true);
    try {
      if (!await CardFavorites.save(next)) {
        throw StateError('Favoritos indisponíveis.');
      }
      if (!mounted) return;
      setState(() {
        _favorites = next;
        final type = _favoriteType;
        if (type != null &&
            !next.any((item) => FavoriteCardType.of(item) == type)) {
          _favoriteType = null;
        }
      });
    } catch (_) {
      if (mounted) _favoriteMessage('Não foi possível salvar os favoritos.');
    } finally {
      if (mounted) setState(() => _favoriteBusy = false);
    }
  }

  void _favoriteMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  void _changeSegment(bool favorites) {
    if (favorites == _showFavorites) return;
    _suggestDebounce?.cancel();
    _scanEpoch++;
    FocusScope.of(context).unfocus();
    setState(() {
      _showFavorites = favorites;
      _suggesting = false;
      _suggestions = const [];
    });
  }

  @override
  void didUpdateWidget(covariant MiaugicCardsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _scanEpoch++;
  }

  @override
  void dispose() {
    _scanEpoch++;
    _clearHistory();
    _scope?.removeListener(_scopeChanged);
    _suggestDebounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _editQuery(String text) {
    _suggestDebounce?.cancel();
    final canSuggest = text.trim().runes.length >= 3;
    final cached = canSuggest ? _catalog.cachedCardSuggestions(text) : null;
    setState(() {
      _invalidate();
      _cards = null;
      _error = null;
      _suggestions = cached ?? const [];
      _suggesting = canSuggest && cached == null;
    });
    if (!_suggesting) return;
    final generation = _generation;
    bool current() =>
        mounted && !_showFavorites && generation == _generation && _suggesting;
    _suggestDebounce = Timer(const Duration(milliseconds: 200), () async {
      if (!current()) return;
      final names = await _catalog.suggestCardNames(
        text,
        stillCurrent: current,
      );
      if (current()) {
        setState(() {
          _suggestions = names;
          _suggesting = false;
        });
      }
    });
  }

  Future<void> _scanCard() async {
    if (_scanBusy || _busy || _showFavorites || !widget.active) return;
    final epoch = ++_scanEpoch;
    final generation = _generation;
    bool current() =>
        mounted &&
        widget.active &&
        !_showFavorites &&
        epoch == _scanEpoch &&
        generation == _generation;
    FocusScope.of(context).unfocus();
    _suggestDebounce?.cancel();
    setState(() => _scanBusy = true);
    try {
      List<String>? captured;
      String? error;
      try {
        captured = await (widget.captureCard ?? captureCardNames)();
      } catch (exception) {
        error = cardScanFailureMessage(exception);
      }
      if (!mounted || !current() || (captured == null && error == null)) return;
      final candidates = cardNameCandidates(captured ?? const []);
      if (candidates.isEmpty && error == null) {
        error = 'Nenhum texto legível na foto. Aproxime a câmera do título ou digite o nome da carta.';
      }
      final query = await showDialog<String>(
        context: context,
        builder: (_) => _CardScanReview(candidates: candidates, error: error),
      );
      if (!current() || query == null || !validScanName(query)) return;
      _query.text = query;
      // Do not use selected: the normal results preserve ambiguous printings.
      // No request is made until the user confirms the editable query.
      await _search();
    } finally {
      if (mounted) setState(() => _scanBusy = false);
    }
  }

  Future<void> _selectSuggestion(String name) async {
    _query.text = name;
    await _search(selected: name);
  }

  Future<void> _search({String? selected}) async {
    if (_busy) return;
    _suggestDebounce?.cancel();
    FocusScope.of(context).unfocus();
    _scope?.removeListener(_scopeChanged);
    _scope = null;
    setState(() {
      _invalidate();
      _busy = true;
      _error = null;
      _cards = null;
    });
    final generation = _generation;
    final query = _query.text;
    final previous = _catalogSearch;
    if (previous != null) {
      try {
        await previous;
      } catch (_) {
        // This response belongs to an obsolete query.
      }
    }
    if (!mounted || generation != _generation) return;
    final request = _catalog.search(
      query,
      catalog: true,
      includeOracleText: widget.onUseInDeck != null,
    );
    _catalogSearch = request;
    List<MesaCardArt>? found;
    try {
      found = await request;
      if (mounted && generation == _generation) {
        setState(() => _cards = found);
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(
          () => _error = error is MesaArtSearchProblem
              ? error.message
              : 'Sem acesso ao Scryfall. Confira a conexão e tente novamente.',
        );
      }
    } finally {
      if (identical(_catalogSearch, request)) _catalogSearch = null;
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
      }
    }
    if (!mounted ||
        generation != _generation ||
        _showFavorites ||
        selected == null ||
        found == null) {
      return;
    }
    final name = selected.trim().toLowerCase();
    final exact = <String, MesaCardArt>{};
    for (final card in found) {
      if (card.catalogName.toLowerCase() == name ||
          card.name.toLowerCase() == name) {
        exact.putIfAbsent(card.catalogName, () => card);
      }
    }
    if (exact.length == 1) await _consult(exact.values.single);
  }

  Future<void> _consult(MesaCardArt card) async {
    final lookup = widget.ligaPrice;
    final name = card.catalogName;
    if (lookup == null ||
        _denied ||
        _prices.containsKey(name) ||
        _loadingPrices.contains(name)) {
      return;
    }
    final generation = _generation;
    bool current() => mounted && generation == _generation;
    setState(() {
      _loadingPrices.add(name);
      _failedPrices.remove(name);
    });
    if (!_allowed) {
      var allowed = false;
      try {
        allowed = await (widget.authorizePrices?.call() ?? Future.value(true));
      } catch (_) {
        // The direct link remains available for every result.
      }
      if (!current()) return;
      _watchScope();
      if (!allowed) {
        setState(() {
          _denied = true;
          _loadingPrices.remove(name);
        });
        return;
      }
      setState(() {
        _allowed = true;
        _enableHistory();
      });
    }
    final scope = _scope?.value;
    bool active() => current() && identical(scope, _scope?.value);
    try {
      final value = await lookup({
        'name': name,
        'mode': 'cheapest_edition',
        'finish': 'both',
      });
      final price = CardsGuidePrice.parse(value, name);
      if (!active()) return;
      final historyKey = _currentHistoryKey();
      // Price remains available even if local history cannot be saved.
      setState(() => _prices[name] = price);
      if (historyKey != null) {
        bool allowed() => _stillHistoryAllowed(generation, scope, historyKey);
        try {
          final saved = await PriceHistory.record(
            historyKey,
            name,
            PriceHistory.fromGuide(price),
            stillAllowed: allowed,
          );
          if (!allowed()) return;
          if (saved == null) {
            setState(() => _historySaveFailed.add(name));
          } else {
            setState(
              () => _history[name] = PriceHistory.compact([
                ...saved,
                ...?_history[name],
              ]),
            );
          }
        } catch (_) {
          if (allowed()) setState(() => _historySaveFailed.add(name));
        }
      }
    } catch (_) {
      if (active()) {
        // The endpoint may have revoked pilot access; the failure contract
        // does not distinguish authorization from other transport failures.
        // Fail closed locally until the next explicit consultation.
        setState(() {
          _invalidate();
          _failedPrices.add(name);
        });
      }
    } finally {
      if (active()) setState(() => _loadingPrices.remove(name));
    }
  }

  Widget _localHistory(MesaCardArt card) {
    if (_currentHistoryKey() == null) return const SizedBox.shrink();
    final name = card.catalogName;
    if (!_prices.containsKey(name) && !_loadingPrices.contains(name)) {
      return const SizedBox.shrink();
    }
    if (!_history.containsKey(name) && !_historyLoading.contains(name)) {
      final generation = _generation;
      final key = _currentHistoryKey();
      scheduleMicrotask(() {
        if (mounted &&
            generation == _generation &&
            _currentHistoryKey() == key) {
          unawaited(_loadHistory(name));
        }
      });
    }
    return PriceHistorySection(
      catalogName: name,
      samples: _history[name] ?? const [],
      open: widget.open,
    );
  }

  Future<void> _open(Uri uri) async {
    var opened = false;
    try {
      opened = await widget.open(uri);
    } catch (_) {
      // Preserve the search result if no external browser is available.
    }
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Não foi possível abrir a LigaMagic.')),
    );
  }

  String _edition(MesaCardArt card) {
    final parts = card.source.pathSegments;
    final code = parts.length >= 3
        ? '${parts[1].toUpperCase()} · nº ${parts[2]}'
        : null;
    return [card.editionName, code].nonNulls.join(' · ');
  }

  Widget _previewImage(Uri uri, {required bool enlarged}) => Image.network(
    uri.toString(),
    fit: enlarged ? BoxFit.contain : BoxFit.cover,
    excludeFromSemantics: true,
    frameBuilder: cardClipboardFrameBuilder,
    errorBuilder: (context, error, stackTrace) => const CardCopyFrame(
      image: null,
      child: Center(child: Icon(Icons.image_not_supported_outlined)),
    ),
  );

  Future<void> _standaloneArts(BuildContext previewContext, MesaCardArt card) =>
      showStandaloneCardArt(
        previewContext,
        card: card,
        catalog: _catalog,
        openLiga: () => _open(ligaMagicCardUrl(card.catalogName)),
      );

  void _openCardPreview(MesaCardArt card, Uri uri) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: SizedBox(
          width: 340,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(card.name),
                trailing: IconButton(
                  tooltip: 'Fechar prévia',
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: InteractiveViewer(
                    maxScale: 3,
                    child: AspectRatio(
                      aspectRatio: 0.72,
                      child: _previewImage(uri, enlarged: true),
                    ),
                  ),
                ),
              ),
              if (card.oracleId != null)
                TextButton.icon(
                  onPressed: () => _standaloneArts(dialogContext, card),
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('Outras artes'),
                ),
              TextButton.icon(
                onPressed: () => _open(ligaMagicCardUrl(card.catalogName)),
                icon: const Icon(Icons.local_offer_outlined),
                label: const Text('Ver na LigaMagic'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _useInDeck(MesaCardArt card) async {
    final action = widget.onUseInDeck;
    if (action == null || _deckActionBusy || !widget.active) return;
    setState(() => _deckActionBusy = true);
    try {
      await action(card);
    } finally {
      if (mounted) setState(() => _deckActionBusy = false);
    }
  }

  Widget _card(
    BuildContext context,
    MesaCardArt card, {
    bool showPrinting = false,
    bool showPreview = false,
    bool showFavoriteThumbnail = false,
  }) {
    final favorite = _isFavorite(card);
    final fullThumbnail = card.cardThumbnail ?? card.cardPreview;
    final thumbnail = showPreview || showFavoriteThumbnail
        ? fullThumbnail ?? (showFavoriteThumbnail ? card.image : null)
        : null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (thumbnail != null) ...[
                  Tooltip(
                    message: fullThumbnail == null
                        ? 'Ampliar arte: ${card.name}'
                        : 'Ampliar carta: ${card.name}',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: InkWell(
                        onTap: () => _openCardPreview(
                          card,
                          card.cardPreview ?? thumbnail,
                        ),
                        child: SizedBox(
                          width: 56,
                          height: 78,
                          child: _previewImage(thumbnail, enlarged: false),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        card.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (card.catalogName != card.name) Text(card.catalogName),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: favorite
                      ? 'Remover dos favoritos'
                      : 'Favoritar carta',
                  onPressed: _favoriteBusy || _favoriteLoadFailed
                      ? null
                      : () => _toggleFavorite(card),
                  icon: Icon(favorite ? Icons.favorite : Icons.favorite_border),
                ),
              ],
            ),
            if (showPrinting)
              if (_edition(card) case final edition when edition.isNotEmpty)
                Text(edition),
            if (_prices[card.catalogName] case final price?)
              CardsInlineGuide(price: price, setSymbol: widget.setSymbol)
            else if (_loadingPrices.contains(card.catalogName))
              const LinearProgressIndicator(
                semanticsLabel: 'Consultando preço da carta',
              )
            else if (widget.ligaPrice != null && !_denied) ...[
              if (_failedPrices.contains(card.catalogName))
                const Text('Preço de referência indisponível.'),
              TextButton(
                onPressed: () => _consult(card),
                child: const Text('Consultar preço'),
              ),
            ],
            if (_historySaveFailed.contains(card.catalogName))
              Semantics(
                liveRegion: true,
                child: const Text(
                  'Preço consultado. Não foi possível salvar no histórico.',
                ),
              ),
            _localHistory(card),
            if (widget.onUseInDeck != null)
              TextButton.icon(
                onPressed: _deckActionBusy ? null : () => _useInDeck(card),
                icon: const Icon(Icons.playlist_add),
                label: const Text('Usar no deck'),
              ),
            Wrap(
              spacing: 4,
              children: [
                if (card.oracleId != null)
                  TextButton.icon(
                    onPressed: () => _standaloneArts(context, card),
                    icon: const Icon(Icons.image_outlined),
                    label: const Text('Outras artes'),
                  ),
                if (showPreview)
                  TextButton.icon(
                    onPressed: () => showMypCardsPopup(
                      context,
                      card: card,
                      open: widget.open,
                    ),
                    icon: const Icon(Icons.receipt_long_outlined),
                    label: const Text('Preços no MYP Cards'),
                  ),
                if (confirmedMypCardProduct(card) case final product?)
                  TextButton(
                    onPressed: () => _open(product.page),
                    child: const Text('Ver no MYP Cards'),
                  ),
                TextButton.icon(
                  onPressed: () => _open(ligaMagicCardUrl(card.catalogName)),
                  icon: const Icon(Icons.local_offer_outlined),
                  label: const Text('Ver na LigaMagic'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _favoriteSection() {
    final categories = _favorites.map(FavoriteCardType.of).toSet();
    return [
      if (_favoriteLoadFailed)
        const Text('Não foi possível abrir os favoritos neste aparelho.')
      else if (_favorites.isEmpty)
        Text(
          _favoriteBusy
              ? 'Abrindo favoritos…'
              : 'Toque no coração de uma carta para salvar aqui.',
        )
      else ...[
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            ChoiceChip(
              label: const Text('Todos'),
              selected: _favoriteType == null,
              onSelected: (_) => setState(() => _favoriteType = null),
            ),
            for (final type in FavoriteCardType.values)
              if (categories.contains(type))
                ChoiceChip(
                  label: Text(type.label),
                  selected: _favoriteType == type,
                  onSelected: (_) => setState(() => _favoriteType = type),
                ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    ];
  }

  Widget _segment() => SegmentedButton<bool>(
    segments: const [
      ButtonSegment(value: false, label: Text('Buscar')),
      ButtonSegment(value: true, label: Text('Favoritos')),
    ],
    selected: {_showFavorites},
    onSelectionChanged: (values) => _changeSegment(values.single),
  );

  Widget _favoriteList(BuildContext context) {
    final visible = _favorites
        .where(
          (card) =>
              _favoriteType == null ||
              FavoriteCardType.of(card) == _favoriteType,
        )
        .toList();
    visible.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: visible.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _favoriteSection(),
          );
        }
        if (index == visible.length + 1) return _notice(context);
        return _card(
          context,
          visible[index - 1],
          showPrinting: true,
          showFavoriteThumbnail: true,
        );
      },
    );
  }

  Widget _notice(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Text(mesaArtNotice, style: Theme.of(context).textTheme.bodySmall),
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: _segment(),
      ),
      Expanded(
        child: _showFavorites ? _favoriteList(context) : _searchList(context),
      ),
    ],
  );

  Widget _suggestionPanel(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      key: const ValueKey('miaugic-card-suggestions'),
      margin: EdgeInsets.zero,
      color: colors.surfaceContainerHigh,
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
            child: Semantics(
              header: true,
              child: Text(
                'Sugestões do Scryfall',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          if (_suggesting)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Semantics(
                liveRegion: true,
                child: const Text('Buscando sugestões…'),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 156),
              child: SingleChildScrollView(
                primary: false,
                child: Column(
                  children: [
                    for (final suggestion in _suggestions)
                      ListTile(
                        minTileHeight: 48,
                        title: Text(suggestion),
                        leading: Icon(Icons.search, color: colors.primary),
                        onTap: () => _selectSuggestion(suggestion),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _searchList(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final cards = _cards ?? const <MesaCardArt>[];
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: cards.length + 2,
      itemBuilder: (context, index) {
        if (index == cards.length + 1) return _notice(context);
        if (index > 0) {
          return _card(context, cards[index - 1], showPreview: true);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Buscar cartas',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (widget.captureCard != null || cardScannerSupported)
                  IconButton(
                    key: const ValueKey('miaugic-card-scan'),
                    tooltip: 'Fotografar carta',
                    onPressed: _busy || _scanBusy ? null : _scanCard,
                    icon: const Icon(Icons.photo_camera_outlined),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('miaugic-cards-search'),
              controller: _query,
              maxLength: 80,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                labelText: 'Nome da carta',
                floatingLabelBehavior: FloatingLabelBehavior.always,
                hintText: 'Ex.: Yuriko ou Anel Solar',
                helperText: 'Português ou inglês',
                hintStyle: TextStyle(color: colors.onSurfaceVariant),
                floatingLabelStyle: TextStyle(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w700,
                ),
                prefixIcon: const Icon(Icons.search),
                counterText: '',
                filled: true,
                fillColor: colors.surfaceContainerHighest,
                border: const OutlineInputBorder(),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: colors.outline),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: colors.primary, width: 2),
                ),
              ),
              onChanged: _editQuery,
              onSubmitted: (_) => _search(),
            ),
            if (_suggesting || _suggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              _suggestionPanel(context),
            ],
            const SizedBox(height: 8),
            FilledButton(
              key: const ValueKey('miaugic-cards-submit'),
              onPressed: _busy ? null : _search,
              child: const Text('Buscar carta'),
            ),
            const SizedBox(height: 12),
            if (_busy)
              const LinearProgressIndicator(semanticsLabel: 'Buscando cartas'),
            if (_error case final error?) Text(error),
            if (_cards?.isEmpty == true)
              const Text(
                'Nenhuma carta encontrada. Confira o nome e tente novamente.',
              ),
          ],
        );
      },
    );
  }
}

class _CardScanReview extends StatefulWidget {
  const _CardScanReview({required this.candidates, this.error});

  final List<String> candidates;
  final String? error;

  @override
  State<_CardScanReview> createState() => _CardScanReviewState();
}

class _CardScanReviewState extends State<_CardScanReview> {
  late final _name = TextEditingController(
    text: widget.candidates.firstOrNull ?? '',
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Conferir carta fotografada'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.error ?? 'Confira o nome antes de buscar. A foto não é enviada; a edição deve ser escolhida nos resultados.',
        ),
        if (widget.candidates.length > 1)
          Wrap(
            spacing: 6,
            children: [
              for (final candidate in widget.candidates)
                ActionChip(
                  label: Text(candidate),
                  onPressed: () => setState(() => _name.text = candidate),
                ),
            ],
          ),
        TextField(
          key: const ValueKey('miaugic-card-scan-name'),
          controller: _name,
          maxLength: 80,
          decoration: const InputDecoration(labelText: 'Nome da carta'),
          onChanged: (_) => setState(() {}),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        key: const ValueKey('miaugic-card-scan-confirm'),
        onPressed: validScanName(_name.text.trim())
            ? () => Navigator.pop(context, _name.text.trim())
            : null,
        child: const Text('Buscar no Scryfall'),
      ),
    ],
  );
}
