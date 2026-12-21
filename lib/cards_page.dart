import 'package:material_ui/material_ui.dart';

import 'mesa_card_art.dart';
import 'mesa_ligamagic.dart';

class MiaugicCardsPage extends StatefulWidget {
  const MiaugicCardsPage({
    super.key,
    this.search,
    this.ligaPrice,
    this.authorizePrices,
    this.setSymbol,
    required this.open,
  });

  final MesaArtSearch? search;
  final LigaPriceLookup? ligaPrice;
  final Future<bool> Function()? authorizePrices;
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

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
      _cards = null;
    });
    try {
      final cards = await _catalog.search(_query.text, catalog: true);
      if (mounted) setState(() => _cards = cards);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is MesaArtSearchProblem
              ? error.message
              : 'Sem acesso ao Scryfall. Confira a conexão e tente novamente.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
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

  Future<void> _showLiga(MesaCardArt card) => showDialog<void>(
    context: context,
    builder: (_) => LigaMagicDialog(
      displayName: card.name,
      catalogName: card.catalogName,
      printing: card.source,
      lookup: widget.ligaPrice,
      authorize: widget.authorizePrices,
      cheapestEdition: true,
      setSymbol: widget.setSymbol,
      open: _open,
    ),
  );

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
        onSubmitted: (_) => _search(),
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
                TextButton.icon(
                  onPressed: () => _showLiga(card),
                  icon: const Icon(Icons.local_offer_outlined),
                  label: Text(
                    widget.ligaPrice == null || widget.authorizePrices != null
                        ? 'Ver na LigaMagic'
                        : 'Preço na LigaMagic',
                  ),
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
