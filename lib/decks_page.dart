import 'package:material_ui/material_ui.dart';

import 'card_favorites.dart';
import 'card_functional_roles.dart';
import 'deck_library.dart';
import 'deck_import.dart';
import 'mesa_card_art.dart';
import 'mesa_ligamagic.dart';
import 'myp_cards_popup.dart';

const _roleLabels = {
  'ramp': 'Ramp',
  'draw': 'Compra de cartas',
  'counter': 'Anulação',
  'removal': 'Remoção',
  'wipe': 'Remoção global',
  'tutor': 'Tutor',
  'protect': 'Proteção',
  'recursion': 'Recursão',
  'gravehate': 'Controle de cemitério',
  'discard': 'Descarte',
  'tokens': 'Fichas',
  'burn': 'Dano direto',
  'lifegain': 'Ganho de vida',
  'wheel': 'Renovação de mão',
  'cost': 'Redução de custo',
  'stax': 'Stax',
  'win': 'Condição de vitória',
};

class MiaugicDecksPage extends StatefulWidget {
  const MiaugicDecksPage({
    super.key,
    this.search,
    this.importCatalog,
    this.open,
    this.ligaPrice,
    this.authorizePrices,
    this.artPreviewBuilder,
    this.artImageProvider,
  });
  final MesaArtSearch? search;
  final DeckImportCatalog? importCatalog;
  final Future<bool> Function(Uri)? open;
  final LigaPriceLookup? ligaPrice;
  final Future<bool> Function()? authorizePrices;
  final Widget Function(MesaCardArt)? artPreviewBuilder;
  final ImageProvider<Object> Function(MesaCardArt)? artImageProvider;
  @override
  State<MiaugicDecksPage> createState() => _MiaugicDecksPageState();
}

class _MiaugicDecksPageState extends State<MiaugicDecksPage> {
  List<LocalDeck> _decks = const [];
  String? _selected;
  bool _busy = true;
  bool _loadFailed = false;
  late final _catalog = widget.search ?? MesaArtSearch();
  late final _importCatalog = widget.importCatalog ?? DeckImportCatalog();

  LocalDeck? get _deck {
    for (final deck in _decks) {
      if (deck.id == _selected) return deck;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _busy = true;
        _loadFailed = false;
      });
    }
    try {
      final decks = await DeckLibrary.load();
      if (mounted) setState(() => _decks = decks);
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _commit(List<LocalDeck> next, {String? select}) async {
    if (_busy || _loadFailed) return;
    setState(() => _busy = true);
    try {
      await DeckLibrary.save(next, expected: _decks);
      if (mounted) {
        setState(() {
          _decks = List.unmodifiable(next);
          _selected = select ?? _selected;
        });
      }
    } on DeckSaveUncertain {
      if (mounted) setState(() => _loadFailed = true);
      _message(
        'Não foi possível confirmar o salvamento. Recarregue os decks antes de editar.',
      );
    } catch (_) {
      _message('Não foi possível salvar estes dados.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askName(String title, [String current = '']) async {
    return showDialog<String>(
      context: context,
      builder: (_) => _DeckNameDialog(title: title, initial: current),
    );
  }

  Future<void> _create() async {
    if (_busy || _loadFailed) return;
    if (_decks.length >= DeckLibrary.maxDecks) {
      _message('Limite local de decks atingido.');
      return;
    }
    final name = await _askName('Novo deck');
    if (!mounted || name == null || _busy) return;
    final deck = LocalDeck.create(name);
    await _commit([..._decks, deck], select: deck.id);
  }

  Future<void> _import() async {
    if (_busy || _loadFailed) return;
    if (_decks.length >= DeckLibrary.maxDecks) {
      _message('Limite local de decks atingido.');
      return;
    }
    final deck = await showDialog<LocalDeck>(
      context: context,
      builder: (_) => _DeckImportDialog(catalog: _importCatalog),
    );
    if (!mounted ||
        deck == null ||
        _busy ||
        _loadFailed ||
        _decks.length >= DeckLibrary.maxDecks) {
      return;
    }
    await _commit([..._decks, deck], select: deck.id);
  }

  Future<void> _rename(LocalDeck deck) async {
    final name = await _askName('Renomear deck', deck.name);
    if (!mounted || _busy || name == null || _deck?.revision != deck.revision) {
      return;
    }
    await _replace(deck.rename(name));
  }

  Future<void> _replace(LocalDeck deck) => _commit([
    for (final item in _decks)
      if (item.id == deck.id) deck else item,
  ]);

  Future<void> _change(LocalDeck deck, MesaCardArt card, int delta) async {
    if (_busy || _deck?.revision != deck.revision) return;
    try {
      await _replace(deck.changeCard(card, delta));
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _add(LocalDeck deck) async {
    final card = await showDialog<MesaCardArt>(
      context: context,
      builder: (_) => _DeckCardSearch(catalog: _catalog),
    );
    if (!mounted || card == null || _deck?.id != deck.id) return;
    await _change(deck, card, 1);
  }

  Future<void> _changeReserve(LocalDeck deck, DeckCard row, int delta) async {
    if (_busy || _deck?.revision != deck.revision) return;
    try {
      await _replace(deck.changeReserve(row, delta));
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _chooseArt(LocalDeck deck, DeckCard row) async {
    final choice = await showDialog<_DeckArtChoice>(
      context: context,
      builder: (_) => _DeckArtDialog(
        row: row,
        catalog: _catalog,
        previewBuilder: widget.artPreviewBuilder,
        imageProvider: widget.artImageProvider,
      ),
    );
    if (!mounted ||
        choice == null ||
        _busy ||
        _loadFailed ||
        _deck?.id != deck.id ||
        _deck?.revision != deck.revision) {
      return;
    }
    try {
      final next = deck.chooseArt(row.id, choice.art);
      if (!identical(next, deck)) await _replace(next);
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _cardDetails(DeckCard row) async {
    final open = widget.open;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(row.card.name),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 160,
                  child: Center(
                    child: _deckArtPreview(
                      row.displayedArt,
                      widget.artPreviewBuilder,
                    ),
                  ),
                ),
                if (row.card.editionName case final edition?) Text(edition),
                if (row.card.typeLine case final type?) Text(type),
                if (row.alternateArt != null)
                  const Text(
                    'Arte escolhida separadamente da edição da carta.',
                  ),
                const SizedBox(height: 8),
                const Text('Preços da carta original'),
                LayoutBuilder(
                  builder: (_, bounds) {
                    final width = bounds.maxWidth >= 260
                        ? (bounds.maxWidth - 8) / 2
                        : bounds.maxWidth;
                    return Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        SizedBox(
                          width: width,
                          child: OutlinedButton(
                            onPressed: open == null
                                ? null
                                : () => showMypCardsPopup(
                                    dialogContext,
                                    card: row.card,
                                    open: open,
                                  ),
                            child: const Text('MYP Cards\nConsultar'),
                          ),
                        ),
                        SizedBox(
                          width: width,
                          child: OutlinedButton(
                            onPressed: open == null
                                ? null
                                : () => showDialog<void>(
                                    context: dialogContext,
                                    builder: (_) => LigaMagicDialog(
                                      displayName: row.card.name,
                                      catalogName: row.card.catalogName,
                                      printing: row.card.source,
                                      cheapestEdition: true,
                                      lookup: widget.authorizePrices == null
                                          ? null
                                          : widget.ligaPrice,
                                      authorize: widget.authorizePrices,
                                      open: (uri) async {
                                        await open(uri);
                                      },
                                    ),
                                  ),
                            child: const Text('LigaMagic\nConsultar'),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const Text(
                  'Consulte cada fonte quando quiser. Nenhum preço é estimado aqui.',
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

  Widget _row(
    LocalDeck deck,
    DeckCard row,
    List<String>? roles, {
    bool reserve = false,
  }) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(row.card.name, style: Theme.of(context).textTheme.titleMedium),
          if (row.card.editionName case final edition?) Text(edition),
          if (row.card.typeLine case final type?) Text(type),
          Wrap(
            spacing: 4,
            children: [
              TextButton.icon(
                onPressed: _busy ? null : () => _chooseArt(deck, row),
                icon: const Icon(Icons.image_outlined),
                label: Text(
                  row.alternateArt == null ? 'Outras artes' : 'Arte escolhida',
                ),
              ),
              TextButton.icon(
                onPressed: _busy ? null : () => _cardDetails(row),
                icon: const Icon(Icons.info_outline),
                label: const Text('Detalhes e preços'),
              ),
            ],
          ),
          if (roles == null)
            const Text('Funções: sem dados')
          else if (roles.isEmpty)
            const Text('Funções: nenhuma identificada')
          else
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final role in roles)
                  Chip(label: Text(_roleLabels[role] ?? role)),
              ],
            ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: 'Remover uma cópia de ${row.card.name}',
                onPressed: _busy
                    ? null
                    : () => reserve
                          ? _changeReserve(deck, row, -1)
                          : _change(deck, row.card, -1),
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text('${row.quantity}'),
              IconButton(
                tooltip: 'Adicionar uma cópia de ${row.card.name}',
                onPressed: _busy
                    ? null
                    : () => reserve
                          ? _changeReserve(deck, row, 1)
                          : _change(deck, row.card, 1),
                icon: const Icon(Icons.add_circle_outline),
              ),
              if (!reserve)
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => _replace(
                          deck.chooseCommander(
                            deck.commanderRowId == row.id ? null : row.id,
                          ),
                        ),
                  child: Text(
                    deck.commanderRowId == row.id
                        ? 'Tirar comandante'
                        : 'Definir comandante',
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_loadFailed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Não foi possível confirmar os dados salvos. Recarregue antes de editar.',
              ),
              TextButton(
                onPressed: _busy ? null : _load,
                child: const Text('Tentar novamente'),
              ),
            ],
          ),
        ),
      );
    }
    final deck = _deck;
    if (_busy && _decks.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (deck == null) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Meus decks', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _create,
            icon: const Icon(Icons.add),
            label: const Text('Novo deck'),
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : _import,
            icon: const Icon(Icons.content_paste),
            label: const Text('Importar lista de deck'),
          ),
          if (_decks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(
                'Crie seu primeiro deck. Ele fica salvo neste dispositivo.',
              ),
            ),
          for (final item in _decks)
            Card(
              child: ListTile(
                title: Text(item.name),
                subtitle: Text(
                  '${item.count} ${item.count == 1 ? 'carta' : 'cartas'}'
                  '${item.sideboardCount == 0 ? '' : ' · Reserva: ${item.sideboardCount}'}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _busy ? null : () => setState(() => _selected = item.id),
              ),
            ),
        ],
      );
    }
    final commander = deck.commander;
    final rolesByRow = {
      for (final row in deck.cards) row.id: row.functionalRoles,
    };
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy ? null : () => setState(() => _selected = null),
            icon: const Icon(Icons.arrow_back),
            label: const Text('Meus decks'),
          ),
        ),
        Text(deck.name, style: Theme.of(context).textTheme.headlineSmall),
        Text(
          '${deck.count} ${deck.count == 1 ? 'carta' : 'cartas'} · rascunho local',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const Text('A legalidade do deck ainda não é verificada.'),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _busy ? null : () => _add(deck),
          icon: const Icon(Icons.search),
          label: const Text('Adicionar carta'),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : _import,
          icon: const Icon(Icons.content_paste),
          label: const Text('Importar novo deck'),
        ),
        OutlinedButton.icon(
          onPressed: _busy ? null : () => _rename(deck),
          icon: const Icon(Icons.edit_outlined),
          label: const Text('Renomear deck'),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (deck.cards.isNotEmpty) _roleSummary(deck, rolesByRow),
        if (commander != null) ...[
          const SizedBox(height: 12),
          Text('Comandante', style: Theme.of(context).textTheme.titleLarge),
          _row(deck, commander, rolesByRow[commander.id]),
        ],
        for (final category in FavoriteCardType.values)
          if (deck.cards.any(
            (row) =>
                row.id != deck.commanderRowId &&
                FavoriteCardType.of(row.card) == category,
          ))
            _category(deck, category, rolesByRow),
        if (deck.sideboard.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(
            'Reserva (${deck.sideboardCount})',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          for (final row in deck.sideboard)
            _row(deck, row, row.functionalRoles, reserve: true),
        ],
        if (deck.cards.isEmpty)
          const Text('Adicione cartas do catálogo para montar seu deck.'),
      ],
    );
  }

  Widget _roleSummary(LocalDeck deck, Map<String, List<String>?> rolesByRow) {
    final counts = <String, int>{};
    var unknown = 0;
    for (final row in deck.cards) {
      final roles = rolesByRow[row.id];
      if (roles == null) {
        unknown += row.quantity;
        continue;
      }
      for (final role in roles) {
        counts[role] = (counts[role] ?? 0) + row.quantity;
      }
    }
    return ExpansionTile(
      key: const ValueKey('deck-functional-roles'),
      title: const Text('Funções estimadas'),
      subtitle: Text('$unknown ${unknown == 1 ? 'carta' : 'cartas'} sem dados'),
      children: [
        const Text(
          'Classificação local aproximada. Uma carta pode ter várias funções.',
        ),
        if (counts.isEmpty) const Text('Nenhuma função identificada.'),
        for (final role in cardFunctionalRoleKeys)
          if (counts.containsKey(role))
            ListTile(
              dense: true,
              title: Text(_roleLabels[role] ?? role),
              trailing: Text('${counts[role]}'),
            ),
      ],
    );
  }

  Widget _category(
    LocalDeck deck,
    FavoriteCardType category,
    Map<String, List<String>?> rolesByRow,
  ) {
    final rows = deck.cards
        .where(
          (row) =>
              row.id != deck.commanderRowId &&
              FavoriteCardType.of(row.card) == category,
        )
        .toList();
    final count = rows.fold<int>(0, (total, row) => total + row.quantity);
    return ExpansionTile(
      key: ValueKey(category),
      initiallyExpanded: true,
      title: Text('${category.label} ($count)'),
      children: [for (final row in rows) _row(deck, row, rolesByRow[row.id])],
    );
  }
}

Widget _deckArtPreview(
  MesaCardArt art,
  Widget Function(MesaCardArt)? builder,
) =>
    builder?.call(art) ??
    Image.network(
      (art.cardPreview ?? art.image).toString(),
      fit: BoxFit.contain,
      cacheWidth: 360,
      errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
    );

class _DeckArtChoice {
  const _DeckArtChoice(this.art);
  final MesaCardArt? art;
}

class _DeckArtDialog extends StatefulWidget {
  const _DeckArtDialog({
    required this.row,
    required this.catalog,
    this.previewBuilder,
    this.imageProvider,
  });
  final DeckCard row;
  final MesaArtSearch catalog;
  final Widget Function(MesaCardArt)? previewBuilder;
  final ImageProvider<Object> Function(MesaCardArt)? imageProvider;

  @override
  State<_DeckArtDialog> createState() => _DeckArtDialogState();
}

class _DeckArtDialogState extends State<_DeckArtDialog>
    with SingleTickerProviderStateMixin {
  late final List<MesaCardArt> _arts = [
    widget.row.card,
    if (widget.row.alternateArt case final art?) art,
  ];
  late int _index = widget.row.alternateArt == null ? 0 : 1;
  bool _loading = false;
  String? _status;
  String? _imageError;
  late int _target = _index;
  final _frames = <int, _DeckArtFrame>{};
  final _providers = <int, ImageProvider<Object>>{};
  bool _started = false;
  late final AnimationController _slide;
  ImageInfo? _outgoing;
  double _slideDirection = 1;

  bool get _customPreview =>
      widget.previewBuilder != null && widget.imageProvider == null;

  bool get _canUse =>
      _customPreview ||
      (_index == _target &&
          _outgoing == null &&
          _frames[_index]?.info != null);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _warmWindow();
    } else if (_outgoing != null && MediaQuery.of(context).disableAnimations) {
      _slide.value = 1;
    }
  }

  // Keep only the displayed frame, the requested frame and its two neighbours.
  // The Flutter image cache can reuse evicted providers without retaining every
  // decoded printing in this dialog.
  void _warmWindow() {
    if (!_started || _customPreview) return;
    final keep = <int>{
      _index,
      _target,
      if (_target > 0) _target - 1,
      if (_target + 1 < _arts.length) _target + 1,
    };
    for (final index in _frames.keys.toList()) {
      if (!keep.contains(index)) {
        _frames.remove(index)!.close();
      }
    }
    _watch(_target);
    for (final index in keep) {
      _watch(index);
    }
  }

  void _watch(int index) {
    if (_frames.containsKey(index)) return;
    final art = _arts[index];
    final provider = _providers.putIfAbsent(
      index,
      () =>
          widget.imageProvider?.call(art) ??
          ResizeImage.resizeIfNeeded(
            360,
            null,
            NetworkImage((art.cardPreview ?? art.image).toString()),
          ),
    );
    final stream = provider.resolve(createLocalImageConfiguration(context));
    final frame = _DeckArtFrame(stream);
    _frames[index] = frame;
    frame.listener = ImageStreamListener(
      (info, _) {
        if (!mounted || _frames[index] != frame || frame.info != null) {
          info.dispose();
          return;
        }
        frame.info = info;
        if (index == _target) _commitReady(index);
      },
      onError: (_, _) {
        if (!mounted || _frames[index] != frame || frame.info != null) return;
        frame.failed = true;
        if (index == _target) {
          setState(() {
            _target = _index;
            _imageError = 'Não foi possível carregar esta arte.';
          });
        }
      },
    );
    stream.addListener(frame.listener);
  }

  void _move(int delta) {
    final next = _target + delta;
    if (next < 0 || next >= _arts.length) return;
    setState(() {
      _target = next;
      _imageError = null;
      if (_customPreview) {
        _index = next;
      } else if (_frames[next]?.failed == true) {
        _target = _index;
        _imageError = 'Não foi possível carregar esta arte.';
      }
    });
    if (!_customPreview && _target == next) _commitReady(next);
    _warmWindow();
  }

  void _commitReady(int index) {
    if (index != _target || _frames[index]?.info == null) return;
    // A rapid turn can change the destination while a slide is running.
    // Complete the current pair first; only the latest ready target is next.
    if (_outgoing != null) return;
    final previous = _frames[_index]?.info;
    ImageInfo? outgoing;
    if (previous != null &&
        index != _index &&
        !MediaQuery.of(context).disableAnimations) {
      // Own a separate reference until the outgoing frame stops painting.
      outgoing = previous.clone();
    }
    setState(() {
      if (outgoing != null) {
        _slideDirection = index > _index ? 1 : -1;
        _outgoing = outgoing;
      }
      _index = index;
      _imageError = null;
    });
    if (outgoing != null) _slide.forward(from: 0);
  }

  void _slideStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    final outgoing = _outgoing;
    if (outgoing == null) return;
    setState(() => _outgoing = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => outgoing.dispose());
    if (_target != _index) _commitReady(_target);
    _warmWindow();
  }

  Widget _rawFrame(ImageInfo info, String key) => RawImage(
    key: Key(key),
    image: info.image,
    scale: info.scale,
    fit: BoxFit.contain,
  );

  Widget _preview(MesaCardArt art) {
    if (_customPreview) {
      return _deckArtPreview(art, widget.previewBuilder);
    }
    final info = _frames[_index]?.info;
    if (info == null) {
      return Center(
        child: Icon(
          _frames[_index]?.failed == true
              ? Icons.broken_image_outlined
              : Icons.image_outlined,
        ),
      );
    }
    final current = _rawFrame(info, 'deck-art-decoded-frame');
    final outgoing = _outgoing;
    if (outgoing == null) return current;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          SlideTransition(
            key: const Key('deck-art-slide-out'),
            position: _slide.drive(
              Tween<Offset>(
                begin: Offset.zero,
                end: Offset(-_slideDirection, 0),
              ),
            ),
            child: _rawFrame(outgoing, 'deck-art-outgoing-frame'),
          ),
          SlideTransition(
            key: const Key('deck-art-slide-in'),
            position: _slide.drive(
              Tween<Offset>(
                begin: Offset(_slideDirection, 0),
                end: Offset.zero,
              ),
            ),
            child: current,
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _slide.removeStatusListener(_slideStatus);
    _slide.dispose();
    _outgoing?.dispose();
    _outgoing = null;
    for (final frame in _frames.values) {
      frame.close();
    }
    _frames.clear();
    _providers.clear();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _slide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    )..addStatusListener(_slideStatus);
    if (widget.row.card.oracleId == null) {
      _status = 'Carta antiga sem identidade confirmada. Não é possível buscar outras artes.';
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final found = await widget.catalog.printings(widget.row.card);
      if (!mounted) return;
      setState(() {
        final seen = _arts.map((art) => art.image.path).toSet();
        _arts.addAll(
          found.where(
            (art) =>
                DeckCard.canUseAlternate(widget.row.card, art) &&
                seen.add(art.image.path),
          ),
        );
        _status = _arts.length == 1
            ? 'Nenhuma outra arte confirmada nesta consulta.'
            : 'Até 8 resultados do catálogo por consulta, além da arte salva.';
      });
      _warmWindow();
    } on MesaArtSearchProblem catch (error) {
      if (mounted) setState(() => _status = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _status = 'Não foi possível consultar as artes.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final art = _arts[_index];
    return AlertDialog(
      title: const Text('Outras artes'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Arte ${_index + 1} de ${_arts.length}'),
              Row(
                children: [
                  IconButton(
                    tooltip: 'Arte anterior',
                    onPressed: _target == 0 ? null : () => _move(-1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: SizedBox(height: 180, child: _preview(art)),
                  ),
                  IconButton(
                    tooltip: 'Próxima arte',
                    onPressed: _target + 1 == _arts.length
                        ? null
                        : () => _move(1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              Text(
                _index == 0
                    ? 'Arte original'
                    : art.editionName ?? 'Outra impressão',
              ),
              Text(art.artist),
              if (_index != _target) const Text('Preparando próxima arte…'),
              if (_imageError case final error?) Text(error),
              if (_loading) const LinearProgressIndicator(),
              if (_status case final status?) Text(status),
              const Text('A edição, quantidade e função da carta não mudam.'),
              const Text(mesaArtNotice),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        TextButton(
          onPressed: widget.row.alternateArt == null
              ? null
              : () => Navigator.pop(context, const _DeckArtChoice(null)),
          child: const Text('Voltar arte original'),
        ),
        FilledButton(
          onPressed: _canUse
              ? () => Navigator.pop(
                  context,
                  _DeckArtChoice(_index == 0 ? null : art),
                )
              : null,
          child: const Text('Usar arte'),
        ),
      ],
    );
  }
}

class _DeckArtFrame {
  _DeckArtFrame(this.stream);

  final ImageStream stream;
  late final ImageStreamListener listener;
  ImageInfo? info;
  bool failed = false;

  void close() {
    stream.removeListener(listener);
    info?.dispose();
    info = null;
  }
}

class _DeckNameDialog extends StatefulWidget {
  const _DeckNameDialog({required this.title, required this.initial});
  final String title;
  final String initial;
  @override
  State<_DeckNameDialog> createState() => _DeckNameDialogState();
}

class _DeckNameDialogState extends State<_DeckNameDialog> {
  late final _name = TextEditingController(text: widget.initial);
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _name,
      maxLength: 80,
      autofocus: true,
      decoration: const InputDecoration(labelText: 'Nome do deck'),
      onChanged: (_) => setState(() {}),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: _name.text.trim().isEmpty || _name.text.trim().length > 80
            ? null
            : () => Navigator.pop(context, _name.text.trim()),
        child: const Text('Salvar'),
      ),
    ],
  );
}

class _DeckCardSearch extends StatefulWidget {
  const _DeckCardSearch({required this.catalog});
  final MesaArtSearch catalog;
  @override
  State<_DeckCardSearch> createState() => _DeckCardSearchState();
}

class _DeckCardSearchState extends State<_DeckCardSearch> {
  final _query = TextEditingController();
  bool _busy = false;
  String? _error;
  bool _searched = false;
  List<MesaCardArt> _cards = const [];
  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final text = _query.text.trim();
    if (_busy || text.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _searched = true;
      _cards = const [];
    });
    try {
      final cards = await widget.catalog.search(
        text,
        catalog: true,
        includeOracleText: true,
      );
      if (mounted) setState(() => _cards = cards);
    } on MesaArtSearchProblem catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Não foi possível buscar. Tente novamente.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Buscar carta'),
    scrollable: true,
    content: SizedBox(
      width: 500,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _query,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Nome da carta'),
            enabled: !_busy,
            onSubmitted: (_) => _search(),
          ),
          FilledButton(
            onPressed: _busy ? null : _search,
            child: const Text('Pesquisar'),
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null) Text(_error!),
          if (_searched && !_busy && _error == null && _cards.isEmpty)
            const Text('Nenhuma carta encontrada.'),
          SizedBox(
            height: 230,
            child: ListView(
              children: [
                for (final card in _cards)
                  ListTile(
                    title: Text(card.name),
                    subtitle: Text(
                      [
                        if (card.editionName != null) card.editionName!,
                        if (card.typeLine != null) card.typeLine!,
                      ].join(' · '),
                    ),
                    onTap: _busy ? null : () => Navigator.pop(context, card),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
    ],
  );
}

class _DeckImportDialog extends StatefulWidget {
  const _DeckImportDialog({required this.catalog});
  final DeckImportCatalog catalog;

  @override
  State<_DeckImportDialog> createState() => _DeckImportDialogState();
}

class _DeckImportDialogState extends State<_DeckImportDialog> {
  final _name = TextEditingController();
  final _list = TextEditingController();
  bool _busy = false;
  int _generation = 0;
  String? _error;
  DeckImportReview? _review;

  bool get _validName =>
      _name.text.trim().isNotEmpty && _name.text.trim().length <= 80;

  Future<void> _consult() async {
    if (_busy) return;
    DeckImportList parsed;
    try {
      parsed = DeckImportList.parse(_list.text);
    } on FormatException catch (error) {
      setState(() {
        _review = null;
        _error = error.message;
      });
      return;
    }
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _error = null;
      _review = null;
    });
    bool current() => mounted && generation == _generation;
    try {
      final review = await widget.catalog.resolve(
        parsed,
        stillCurrent: current,
      );
      if (current()) setState(() => _review = review);
    } catch (_) {
      if (current()) {
        setState(
          () =>
              _error = 'Não foi possível consultar a lista. Tente mais tarde.',
        );
      }
    } finally {
      if (current()) setState(() => _busy = false);
    }
  }

  void _save() {
    if (_busy || !_validName || _review?.complete != true) return;
    try {
      Navigator.pop(context, _review!.newDeck(_name.text));
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  void dispose() {
    _generation++;
    _name.dispose();
    _list.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    return AlertDialog(
      title: const Text('Importar lista de deck'),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Importa um novo deck. Seus decks existentes não serão alterados.',
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('deck-import-name'),
              controller: _name,
              enabled: !_busy,
              decoration: const InputDecoration(labelText: 'Nome do novo deck'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('deck-import-list'),
              controller: _list,
              enabled: !_busy,
              minLines: 5,
              maxLines: 8,
              decoration: const InputDecoration(
                labelText: 'Cole a lista de cartas',
                hintText: 'Commander\n1 Nome (ABC) 123\nDeck\n4 Nome da carta\nSideboard\n1 Outra carta',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {
                _generation++;
                _review = null;
                _error = null;
              }),
            ),
            const SizedBox(height: 8),
            const Text(
              'Ao consultar, somente os identificadores das cartas serão enviados '
              'ao Scryfall, não o nome do deck. Sem edição, o catálogo escolhe '
              'uma impressão recente; confira na revisão.',
            ),
            FilledButton(
              onPressed: _busy ? null : _consult,
              child: const Text('Consultar cartas'),
            ),
            if (_busy) const LinearProgressIndicator(),
            if (_error case final error?) Text(error),
            if (review != null) ...[
              Text(
                '${review.count} cartas na lista. '
                '${review.complete ? 'Confira antes de salvar.' : 'Há itens a resolver. Edite a lista e consulte novamente.'}',
              ),
              for (final row in review.rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${row.line.label}'
                        '${row.line.commander
                            ? ' • Comandante'
                            : row.line.sideboard
                            ? ' • Reserva'
                            : ''}',
                      ),
                      if (row.card case final card?)
                        Text(
                          '${card.catalogName} · ${card.editionName ?? card.source.path} · ${card.source.pathSegments[1]}/${card.source.pathSegments[2]}',
                        ),
                      if (row.problem case final problem?)
                        Text(
                          problem,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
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
          onPressed: !_busy && _validName && review?.complete == true
              ? _save
              : null,
          child: const Text('Salvar novo deck'),
        ),
      ],
    );
  }
}
