import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'cards_inline_guide.dart';
import 'mesa_card_art.dart';
import 'mesa_ligamagic.dart';

class MiaugicCardsPage extends StatefulWidget {
  const MiaugicCardsPage({
    super.key,
    this.search,
    this.ligaPrice,
    this.authorizePrices,
    this.priceScope,
    this.setSymbol,
    required this.open,
  });

  final MesaArtSearch? search;
  final LigaPriceLookup? ligaPrice;
  final Future<bool> Function()? authorizePrices;
  final ValueListenable<Object>? Function()? priceScope;
  final Widget? Function(String editionCode)? setSymbol;
  final Future<bool> Function(Uri) open;

  @override
  State<MiaugicCardsPage> createState() => _MiaugicCardsPageState();
}

class _MiaugicCardsPageState extends State<MiaugicCardsPage> {
  final _query = TextEditingController();
  late final _catalog = widget.search ?? MesaArtSearch();
  bool _busy = false;
  String? _error;
  List<MesaCardArt>? _cards;
  int _generation = 0;
  bool _allowed = false;
  bool _denied = false;
  List<String> _suggestions = const [];
  Timer? _suggestDebounce;
  ValueListenable<Object>? _scope;
  final _loadingPrices = <String>{};
  final _failedPrices = <String>{};
  final _prices = <String, CardsGuidePrice>{};

  void _invalidate() {
    _generation++;
    _allowed = false;
    _denied = false;
    _suggestions = const [];
    _loadingPrices.clear();
    _failedPrices.clear();
    _prices.clear();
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
  void dispose() {
    _scope?.removeListener(_scopeChanged);
    _suggestDebounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _editQuery(String text) {
    _suggestDebounce?.cancel();
    setState(() {
      _invalidate();
      _cards = null;
      _error = null;
    });
    if (text.trim().runes.length < 3) return;
    final generation = _generation;
    _suggestDebounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted || generation != _generation) return;
      final names = await _catalog.suggestCardNames(text);
      if (mounted && generation == _generation) {
        setState(() => _suggestions = names);
      }
    });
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
    List<MesaCardArt>? found;
    try {
      found = await _catalog.search(_query.text, catalog: true);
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
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted ||
        generation != _generation ||
        selected == null ||
        found == null) {
      return;
    }
    final exact = found
        .where((card) => card.catalogName == selected)
        .firstOrNull;
    if (exact != null) await _consult(exact);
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
      if (!allowed) {
        setState(() {
          _denied = true;
          _loadingPrices.remove(name);
        });
        return;
      }
      _watchScope();
      _allowed = true;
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
      if (active()) setState(() => _prices[name] = price);
    } catch (_) {
      if (active()) setState(() => _failedPrices.add(name));
    } finally {
      if (active()) setState(() => _loadingPrices.remove(name));
    }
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

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text('Buscar cartas', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      const Text('Pesquise pelo nome em português ou inglês no Scryfall.'),
      const SizedBox(height: 12),
      TextField(
        key: const ValueKey('miaugic-cards-search'),
        controller: _query,
        enabled: !_busy,
        maxLength: 80,
        textInputAction: TextInputAction.search,
        decoration: const InputDecoration(
          labelText: 'Nome da carta',
          prefixIcon: Icon(Icons.search),
        ),
        onChanged: _editQuery,
        onSubmitted: (_) => _search(),
      ),
      for (final suggestion in _suggestions)
        ListTile(
          dense: true,
          title: Text(suggestion),
          leading: const Icon(Icons.search),
          onTap: () => _selectSuggestion(suggestion),
        ),
      FilledButton(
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
      for (final card in _cards ?? const <MesaCardArt>[])
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(card.name, style: Theme.of(context).textTheme.titleMedium),
                if (card.catalogName != card.name) Text(card.catalogName),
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
                TextButton.icon(
                  onPressed: () => _open(ligaMagicCardUrl(card.catalogName)),
                  icon: const Icon(Icons.local_offer_outlined),
                  label: const Text('Ver na LigaMagic'),
                ),
              ],
            ),
          ),
        ),
      const SizedBox(height: 12),
      Text(mesaArtNotice, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}
