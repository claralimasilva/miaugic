import 'package:material_ui/material_ui.dart';

import 'card_favorites.dart';
import 'card_functional_roles.dart';
import 'deck_library.dart';
import 'mesa_card_art.dart';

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
  const MiaugicDecksPage({super.key, this.search});
  final MesaArtSearch? search;
  @override
  State<MiaugicDecksPage> createState() => _MiaugicDecksPageState();
}

class _MiaugicDecksPageState extends State<MiaugicDecksPage> {
  List<LocalDeck> _decks = const [];
  String? _selected;
  bool _busy = true;
  bool _loadFailed = false;
  late final _catalog = widget.search ?? MesaArtSearch();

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

  Widget _row(LocalDeck deck, DeckCard row, List<String>? roles) => Card(
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(row.card.name, style: Theme.of(context).textTheme.titleMedium),
          if (row.card.editionName case final edition?) Text(edition),
          if (row.card.typeLine case final type?) Text(type),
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
                onPressed: _busy ? null : () => _change(deck, row.card, -1),
                icon: const Icon(Icons.remove_circle_outline),
              ),
              Text('${row.quantity}'),
              IconButton(
                tooltip: 'Adicionar uma cópia de ${row.card.name}',
                onPressed: _busy ? null : () => _change(deck, row.card, 1),
                icon: const Icon(Icons.add_circle_outline),
              ),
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
                  '${item.count} ${item.count == 1 ? 'carta' : 'cartas'}',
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
        if (deck.cards.isEmpty)
          const Text('Adicione cartas do catálogo para montar seu deck.'),
      ],
    );
  }

  Widget _roleSummary(
    LocalDeck deck,
    Map<String, List<String>?> rolesByRow,
  ) {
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
      children: [
        for (final row in rows) _row(deck, row, rolesByRow[row.id]),
      ],
    );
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
