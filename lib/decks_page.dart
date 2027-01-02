import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' as rendering show ScrollCacheExtent;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'card_favorites.dart';
import 'card_image_clipboard.dart';
import 'card_functional_roles.dart';
import 'card_scanner.dart';
import 'commander_catalog_page.dart';
import 'deck_analysis.dart';
import 'deck_analysis_panel.dart';
import 'deck_backup.dart';
import 'deck_external_links.dart';
import 'deck_library.dart';
import 'deck_card_stack.dart';
import 'deck_import.dart';
import 'deck_improvements.dart';
import 'deck_improvements_panel.dart';
import 'deck_tokens.dart';
import 'deck_undo_snapshot.dart';
import 'mesa_card_art.dart';
import 'mesa_ligamagic.dart';
import 'myp_cards_popup.dart';

Set<String> _frontTypes(DeckCard row) {
  final line = row.card.typeLine ?? '';
  final front = line.split('//').first.split('—').first.toLowerCase();
  return front.split(RegExp(r'\s+')).toSet();
}

bool isDeckCommanderCandidate(DeckCard row) {
  final types = _frontTypes(row);
  if (types.contains('token')) return false;
  final legendary = types.contains('legendary') || types.contains('lendária');
  if (legendary && (types.contains('creature') || types.contains('criatura'))) {
    return true;
  }
  if (!types.contains('planeswalker')) return false;
  final oracle = row.card.oracleMetadata;
  final front = oracle?.faces.firstOrNull ?? oracle?.text ?? '';
  return RegExp(
    r'\b(can be your commander|pode ser (?:o )?seu comandante)\b',
    caseSensitive: false,
  ).hasMatch(front);
}

Set<String> mainDeckSelectionIds(LocalDeck deck) => {
  for (final row in deck.cards)
    if (!_frontTypes(row).contains('token')) row.id,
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
    this.captureCard,
  });
  final MesaArtSearch? search;
  final DeckImportCatalog? importCatalog;
  final Future<bool> Function(Uri)? open;
  final LigaPriceLookup? ligaPrice;
  final Future<bool> Function()? authorizePrices;
  final Widget Function(MesaCardArt)? artPreviewBuilder;
  final ImageProvider<Object> Function(MesaCardArt)? artImageProvider;
  final Future<List<String>?> Function()? captureCard;
  @override
  State<MiaugicDecksPage> createState() => MiaugicDecksPageState();
}

enum _DeckMenuAction {
  importDeck,
  removeRows,
  renameDeck,
  deleteDeck,
  exportTxt,
  exportJson,
  importJson,
  undoCards,
}

enum _LibraryMenuAction { importDeck, restoreJson, exportJson }

enum _DeckCardMenuAction { deleteDeck }

enum _RowMenuAction { details, art, commander, partner, removeAll }

class MiaugicDecksPageState extends State<MiaugicDecksPage> {
  List<LocalDeck> _decks = const [];
  List<BinderCard> _binder = const [];
  bool _showBinder = false;
  CommanderCatalogSection? _catalogSection;

  DeckLibraryState get _library =>
      DeckLibraryState(decks: _decks, binder: _binder);
  int _binderAvailable(MesaCardArt card) => card.oracleId == null
      ? 0
      : _binder
            .where((entry) => entry.card.oracleId == card.oracleId)
            .fold<int>(0, (sum, entry) => sum + entry.quantity);
  String? _selected;
  bool _busy = true;
  bool _loadFailed = false;
  bool _grid = false;
  bool _stack = false;
  int _rows = 3;
  int _columns = 3;
  bool _densityLoaded = false;
  bool _savingDensity = false;
  final _collapsedSections = <String>{};
  final _expandedRoleSections = <String>{};
  String _collectionFilter = 'Todos';
  bool _selecting = false;
  final _selectedRowIds = <String>{};

  bool _visibleRow(DeckCard row) => switch (_collectionFilter) {
    'Tenho' => (row.owned ?? 0) > 0,
    'Faltam' => row.missingCopies,
    _ => true,
  };
  static const _densityKey = 'miaugic.deck_view.v1';
  late final _catalog = widget.search ?? MesaArtSearch();
  late final _importCatalog = widget.importCatalog ?? DeckImportCatalog();
  final _recommendationCache = DeckImprovementCache();
  DeckUndoSnapshot? _lastCardUndo;
  bool _tokenRefresh = false;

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
    _loadDensity();
  }

  Future<void> _loadDensity() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_densityKey);
      final parts = raw?.split(':');
      if (!mounted) return;
      setState(() {
        if (parts != null && parts.length == 3) {
          final rows = int.tryParse(parts[1]);
          final columns = int.tryParse(parts[2]);
          if ((parts.first == 'grid' ||
                  parts.first == 'list' ||
                  parts.first == 'stack') &&
              rows != null &&
              rows >= 2 &&
              rows <= 6 &&
              columns != null &&
              columns >= 1 &&
              columns <= 5) {
            _grid = parts.first == 'grid';
            _stack = parts.first == 'stack';
            _rows = rows;
            _columns = columns;
          }
        }
        _densityLoaded = true;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _densityLoaded = true);
        _message('Não foi possível ler a visualização salva.');
      }
    }
  }

  Future<void> _setDensity({
    bool? grid,
    bool? stack,
    int? rows,
    int? columns,
  }) async {
    if (!_densityLoaded || _savingDensity) return;
    final nextGrid = stack == true ? false : grid ?? _grid;
    final nextStack = grid != null ? false : stack ?? _stack;
    final nextRows = rows ?? _rows;
    final nextColumns = columns ?? _columns;
    if (nextGrid == _grid &&
        nextStack == _stack &&
        nextRows == _rows &&
        nextColumns == _columns) {
      return;
    }
    setState(() => _savingDensity = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setString(
        _densityKey,
        '${nextStack
            ? 'stack'
            : nextGrid
            ? 'grid'
            : 'list'}:$nextRows:$nextColumns',
      );
      if (!saved) throw StateError('View preference not saved');
      if (mounted) {
        setState(() {
          _grid = nextGrid;
          _stack = nextStack;
          _rows = nextRows;
          _columns = nextColumns;
        });
      }
    } catch (_) {
      _message('Não foi possível salvar a visualização.');
    } finally {
      if (mounted) setState(() => _savingDensity = false);
    }
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _busy = true;
        _loadFailed = false;
      });
    }
    try {
      final state = await DeckLibrary.loadState();
      if (mounted) {
        setState(() {
          _decks = state.decks;
          _binder = state.binder;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _message(String text) {
    if (mounted) {
      showMiaugicNotice(context, text);
    }
  }

  Future<void> _commit(
    List<LocalDeck> next, {
    String? select,
    List<BinderCard>? binder,
  }) async {
    if (_busy || _loadFailed) return;
    setState(() => _busy = true);
    try {
      final expected = _library;
      final state = DeckLibraryState(decks: next, binder: binder ?? _binder);
      await DeckLibrary.saveState(state, expected: expected);
      if (mounted) {
        setState(() {
          _decks = state.decks;
          _binder = state.binder;
          final selected = select ?? _selected;
          _selected = next.any((deck) => deck.id == selected) ? selected : null;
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

  Future<int?> _askBinderQuantity(MesaCardArt card, int initial) async {
    var input = '$initial';

    int? validQuantity() {
      final quantity = int.tryParse(input.trim());
      return quantity != null && quantity >= 0 && quantity <= 999
          ? quantity
          : null;
    }

    return showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, update) {
          final valid = validQuantity() != null;
          return AlertDialog(
            title: Text(card.name),
            content: TextFormField(
              key: const Key('binder-quantity'),
              initialValue: '$initial',
              keyboardType: TextInputType.number,
              maxLength: 3,
              decoration: InputDecoration(
                labelText: 'Cópias no fichário (0 a 999)',
                errorText: valid ? null : 'Quantidade inválida.',
              ),
              onChanged: (text) => update(() => input = text),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: valid
                    ? () {
                        // The field can change before this button rebuilds.
                        final quantity = validQuantity();
                        if (quantity != null) {
                          Navigator.pop(dialogContext, quantity);
                        }
                      }
                    : null,
                child: const Text('Salvar'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _editBinder(MesaCardArt card, {bool adding = false}) async {
    if (_busy || _loadFailed || card.oracleId == null) return;
    final expected = DeckLibrary.encodeState(_library);
    final key = BinderCard(card, 1).key;
    final old = _binder.where((item) => item.key == key).firstOrNull;
    final initial = (old?.quantity ?? 0) + (adding ? 1 : 0);
    final quantity = await _askBinderQuantity(
      card,
      initial.clamp(0, 999).toInt(),
    );
    if (!mounted ||
        _busy ||
        _loadFailed ||
        quantity == null ||
        DeckLibrary.encodeState(_library) != expected) {
      return;
    }
    try {
      final next = _library.setBinderQuantity(card, quantity);
      await _commit(next.decks, binder: next.binder);
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _addBinder() async {
    if (_busy || _loadFailed) return;
    final card = await showDialog<MesaCardArt>(
      context: context,
      builder: (_) => _DeckCardSearch(
        catalog: _catalog,
        preview: (art) => _deckArtPreview(art, widget.artPreviewBuilder),
        openLiga: widget.open == null ? null : _openLigaCard,
        confirmOnSelect: true,
        captureCard: widget.captureCard,
      ),
    );
    if (!mounted || card == null || _busy || _loadFailed) return;
    if (card.oracleId == null) {
      _message('Escolha uma carta com identidade confirmada.');
      return;
    }
    await _editBinder(card, adding: true);
  }

  Future<void> _removeBinder(BinderCard entry) async {
    final expected = DeckLibrary.encodeState(_library);
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remover do fichário?'),
        content: Text('${entry.quantity} × ${entry.card.name}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Remover'),
          ),
        ],
      ),
    );
    if (approved != true ||
        !mounted ||
        _busy ||
        _loadFailed ||
        DeckLibrary.encodeState(_library) != expected) {
      return;
    }
    final next = _library.setBinderQuantity(entry.card, 0);
    await _commit(next.decks, binder: next.binder);
  }

  bool backToDeckList() {
    if (_selecting) {
      setState(() {
        _selecting = false;
        _selectedRowIds.clear();
      });
      return true;
    }
    if (!_showBinder && _catalogSection == null && _selected == null) {
      return false;
    }
    setState(() {
      _showBinder = false;
      _catalogSection = null;
      _selected = null;
      _selectedRowIds.clear();
    });
    return true;
  }

  Widget _binderPage() => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: _busy ? null : backToDeckList,
          icon: const Icon(Icons.arrow_back),
          label: const Text('Meus decks'),
        ),
      ),
      Text('Minha coleção', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 4),
      Text(
        'Cartas físicas no fichário, livres para usar. As cartas marcadas '
        'como Tenho em um deck ficam separadas. O backup JSON de decks '
        'não inclui o fichário.',
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed: _busy ? null : _addBinder,
          icon: const Icon(Icons.search),
          label: const Text('Adicionar carta à coleção'),
        ),
      ),
      if (_busy) const LinearProgressIndicator(),
      const SizedBox(height: 12),
      if (_binder.isEmpty)
        const ListTile(title: Text('Sua coleção está vazia.')),
      for (final entry in _binder)
        Card(
          child: ListTile(
            key: ValueKey('binder-${entry.key}'),
            leading: SizedBox(
              width: 38,
              height: 54,
              child: _deckArtPreview(
                entry.card,
                widget.artPreviewBuilder,
                thumbnail: true,
              ),
            ),
            title: Text(entry.card.name),
            subtitle: Text(
              '${entry.quantity} cópia(s)'
              '${entry.card.editionName == null ? '' : ' · ${entry.card.editionName}'}',
            ),
            onTap: _busy ? null : () => _editBinder(entry.card),
            trailing: IconButton(
              tooltip: 'Remover ${entry.card.name} da coleção',
              color: Theme.of(context).colorScheme.error,
              onPressed: _busy ? null : () => _removeBinder(entry),
              icon: const Icon(Icons.delete_outline),
            ),
          ),
        ),
    ],
  );

  Future<Map<String, int>?> _askBinderWithdrawal(DeckCard row, int increase) {
    final matches = _binder
        .where((entry) => entry.card.oracleId == row.card.oracleId)
        .toList();
    final selected = <String, int>{};
    return showDialog<Map<String, int>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, update) {
          final total = selected.values.fold<int>(0, (sum, n) => sum + n);
          return AlertDialog(
            title: const Text('Retirou cartas da coleção?'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Há ${_binderAvailable(row.card)} cópia(s) livres. '
                  'Escolha até $increase para retirar do fichário.',
                ),
                for (final entry in matches)
                  ListTile(
                    title: Text(entry.card.editionName ?? entry.card.name),
                    leading: SizedBox(
                      width: 30,
                      height: 42,
                      child: _deckArtPreview(
                        entry.card,
                        widget.artPreviewBuilder,
                        thumbnail: true,
                      ),
                    ),
                    subtitle: Text('${entry.quantity} disponível(is)'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Diminuir retirada',
                          onPressed: (selected[entry.key] ?? 0) == 0
                              ? null
                              : () => update(
                                  () => selected[entry.key] =
                                      selected[entry.key]! - 1,
                                ),
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                        Text('${selected[entry.key] ?? 0}'),
                        IconButton(
                          tooltip: 'Aumentar retirada',
                          onPressed:
                              total >= increase ||
                                  (selected[entry.key] ?? 0) >= entry.quantity
                              ? null
                              : () => update(
                                  () => selected[entry.key] =
                                      (selected[entry.key] ?? 0) + 1,
                                ),
                          icon: const Icon(Icons.add_circle_outline),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Cancelar'),
              ),
              OutlinedButton(
                onPressed: () => Navigator.pop(dialogContext, <String, int>{}),
                child: const Text('Não, vieram de outro lugar'),
              ),
              FilledButton(
                onPressed: total == 0
                    ? null
                    : () => Navigator.pop(dialogContext, {
                        for (final entry in selected.entries)
                          if (entry.value > 0) entry.key: entry.value,
                      }),
                child: Text('Retirar $total'),
              ),
            ],
          );
        },
      ),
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
      builder: (_) => _DeckImportDialog(
        catalog: _importCatalog,
        search: _catalog,
        preview: (art) => _deckArtPreview(art, widget.artPreviewBuilder),
      ),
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

  Future<void> _exportDecks({LocalDeck? txt}) async {
    if (_busy || _loadFailed || (txt != null && !_isCurrent(txt))) return;
    setState(() => _busy = true);
    try {
      final local = await DeckLibrary.load();
      if (DeckLibrary.encode(local) != DeckLibrary.encode(_decks)) {
        throw const FormatException(
          'A biblioteca mudou. Recarregue antes de exportar.',
        );
      }
      if (!mounted) return;
      final content = txt == null
          ? encodeDeckBackup(local)
          : encodeDeckList(txt);
      final saved =
          await const MethodChannel('com.clara.miaugic/results_backup')
              .invokeMethod<bool>(
                txt == null ? 'createDeckJson' : 'createDeckTxt',
                content,
              );
      if (saved == true) _message('Arquivo salvo.');
    } on FormatException catch (error) {
      _message(error.message);
    } catch (_) {
      _message('Não foi possível salvar o arquivo.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreDecks() async {
    if (_busy || _loadFailed) return;
    final before = DeckLibrary.encode(_decks);
    List<LocalDeck>? imported;
    setState(() => _busy = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Backup JSON',
            extensions: ['json'],
            mimeTypes: ['application/json'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      imported = await readDeckBackup(file.name, file.openRead());
    } on FormatException catch (error) {
      _message(error.message);
    } catch (_) {
      _message('Não foi possível abrir o backup.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    final restored = imported;
    if (!mounted ||
        restored == null ||
        _busy ||
        _loadFailed ||
        before != DeckLibrary.encode(_decks)) {
      return;
    }
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Restaurar backup de decks?'),
        content: Text(
          'Substituir os ${_decks.length} decks locais pelos '
          '${restored.length} decks deste arquivo? Exporte o backup atual se quiser preservá-lo. '
          'As partidas e outros dados não serão alterados.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Restaurar'),
          ),
        ],
      ),
    );
    if (approved == true &&
        mounted &&
        !_busy &&
        !_loadFailed &&
        before == DeckLibrary.encode(_decks)) {
      await _commit(restored);
    }
  }

  Future<void> _setCommanderDesignation(LocalDeck deck, DeckCard row) async {
    if (!_isCurrent(deck)) return;
    try {
      final removing = deck.commanderRowIds.contains(row.id);
      if (!removing && !isDeckCommanderCandidate(row)) return;
      final retain = deck.canRetainPartnerWithPrimary(row.id);
      final next = removing
          ? deck.removeCommander(row.id)
          : deck.chooseCommander(row.id, removePartner: !retain);
      final otherRemoved = [
        for (final leader in deck.commanders)
          if (leader.id != row.id &&
              !next.commanderRowIds.contains(leader.id) &&
              (removing || leader.id == deck.partnerRowId))
            leader.card.name,
      ];
      if (otherRemoved.isNotEmpty) {
        final yes = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Alterar comandantes?'),
            content: Text(
              'Esta alteração também retira ${otherRemoved.join(', ')} '
              'da função de comandante. As cartas continuam no deck.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Confirmar'),
              ),
            ],
          ),
        );
        if (yes != true || !_isCurrent(deck)) return;
      }
      if (_isCurrent(deck) && !identical(deck, next)) await _replace(next);
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _chooseSecondCommander(LocalDeck deck, DeckCard row) async {
    if (!_isCurrent(deck) || !isDeckCommanderCandidate(row)) return;
    try {
      var next = deck;
      final primary = deck.commander;
      if (primary == null || primary.quantity != 1 || row.quantity != 1) {
        throw const FormatException(
          'Escolha dois comandantes com uma cópia de cada.',
        );
      }
      if (primary.card.commanderFacts == null ||
          row.card.commanderFacts == null ||
          primary.card.oracleMetadata == null ||
          row.card.oracleMetadata == null) {
        final confirmed = await _importCatalog.completeAnalysis(
          deck,
          stillCurrent: () => _isCurrent(deck),
          targetCommanderRows: {primary.id, row.id},
        );
        if (!_isCurrent(deck)) return;
        next = deck.withAnalysisMetadata(confirmed);
      }
      final selected = next.choosePartner(row.id);
      if (!identical(selected, deck) && _isCurrent(deck)) {
        await _replace(selected);
      }
    } on FormatException catch (error) {
      _message(error.message);
    } catch (_) {
      _message('Não foi possível confirmar a combinação de comandantes.');
    }
  }

  Future<void> _rename(LocalDeck deck) async {
    final name = await _askName('Renomear deck', deck.name);
    if (!mounted || _busy || name == null || _deck?.revision != deck.revision) {
      return;
    }
    await _replace(deck.rename(name));
  }

  Future<void> _deleteDeck(LocalDeck deck) async {
    bool unchanged() =>
        mounted &&
        !_busy &&
        !_loadFailed &&
        _decks.any((item) => identical(item, deck));
    if (!unchanged()) return;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Excluir deck?'),
        content: Text(
          'Excluir "${deck.name}" e todas as cartas e anotações deste deck? '
          'Os outros decks serão mantidos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Excluir deck'),
          ),
        ],
      ),
    );
    if (approved != true || !unchanged()) return;
    await _commit(_decks.where((item) => item.id != deck.id).toList());
    if (!mounted || _loadFailed || _decks.any((item) => item.id == deck.id)) {
      return;
    }
    _message('Deck excluído.');
  }

  Future<void> _replace(LocalDeck deck) => _commit([
    for (final item in _decks)
      if (item.id == deck.id) deck else item,
  ]);

  bool _isCurrent(LocalDeck deck) =>
      mounted &&
      !_busy &&
      !_loadFailed &&
      _deck?.id == deck.id &&
      _deck?.revision == deck.revision;

  Future<void> _change(
    LocalDeck deck,
    MesaCardArt card,
    int delta, {
    bool requireMissing = false,
  }) async {
    if (!_isCurrent(deck)) return;
    try {
      if (delta < 0) {
        if (deck.commanders.any(
          (commander) =>
              commander.key == deckCatalogKey(card) && commander.quantity == 1,
        )) {
          _message('Tire a carta da função de comandante antes de removê-la.');
          return;
        }
        await _replace(deck.changeCard(card, delta));
        return;
      }
      final next = applyDeckCardAddition(
        deck,
        card,
        requireMissing: requireMissing,
      );
      await _saveCardsWithUndo(deck, next);
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _improvements(LocalDeck deck) async {
    if (!_isCurrent(deck)) return;
    MesaCardArt? considering;
    MesaCardArt? replacement;
    final card = await showDeckImprovements(
      context,
      deck,
      catalog: _catalog,
      preview: (art) => _deckArtPreview(art, widget.artPreviewBuilder),
      onConsidering: (candidate) => considering = candidate,
      onReplace: (candidate) => replacement = candidate,
      openLiga: widget.open == null ? null : _openLigaCard,
      cache: _recommendationCache,
      binderAvailable: _binderAvailable,
      openArt: (previewContext, card) => showStandaloneCardArt(
        previewContext,
        card: card,
        catalog: _catalog,
        openLiga: widget.open == null ? null : () => _openLigaCard(card),
        previewBuilder: widget.artPreviewBuilder,
        imageProvider: widget.artImageProvider,
      ),
      copyEdhrec: deck.commanders.isEmpty || edhrecActiveDeckText(deck).isEmpty
          ? null
          : () => _copyEdhrec(deck),
      openEdhrec: widget.open == null ? null : _openEdhrec,
    );
    if (!mounted || !_isCurrent(deck)) return;
    if (considering != null) {
      await _addConsidering(deck, candidate: considering);
      return;
    }
    if (replacement != null) {
      try {
        final incoming = replacement!;
        final remove = await confirmDeckReplacement(
          context,
          deck,
          incoming,
          preview: (art) => _deckArtPreview(art, widget.artPreviewBuilder),
          openLiga: widget.open == null ? null : _openLigaCard,
        );
        if (remove == null || !_isCurrent(deck)) return;
        await _saveCardsWithUndo(
          deck,
          applyDeckCardAddition(
            deck,
            incoming,
            removeRowId: remove,
            requireMissing: true,
          ),
        );
      } on FormatException catch (error) {
        _message(error.message);
      }
      return;
    }
    if (card == null) return;
    await _change(deck, card, 1, requireMissing: true);
  }

  Future<void> _add(LocalDeck deck) async {
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    final cards = await showDialog<List<MesaCardArt>>(
      context: context,
      builder: (_) => _DeckCardSearch(
        catalog: _catalog,
        preview: (art) =>
            _deckArtPreview(art, widget.artPreviewBuilder, thumbnail: true),
        openLiga: widget.open == null ? null : _openLigaCard,
        multiple: true,
        captureCard: widget.captureCard,
      ),
    );
    if (cards == null || !_isCurrent(deck)) return;
    final operation = deck.count + cards.length > recommendedCommanderDeckSize
        ? await _chooseAddOperation(deck, '${cards.length} cartas')
        : false;
    if (operation == null || !_isCurrent(deck)) return;
    await _applyCardSelection(deck, cards, replace: operation);
  }

  // One final CAS save only: if any replacement is cancelled, none of the
  // selected additions need to be undone or partially re-imported.
  bool _stillStored(LocalDeck deck) =>
      mounted &&
      !_busy &&
      !_loadFailed &&
      _decks.any(
        (item) => item.id == deck.id && item.revision == deck.revision,
      );

  Future<void> _applyCardSelection(
    LocalDeck deck,
    List<MesaCardArt> cards, {
    bool replace = false,
  }) async {
    if (!_stillStored(deck) || cards.isEmpty || cards.length > 100) return;
    var next = deck;
    try {
      for (final card in cards) {
        String? removeRowId;
        if (replace) {
          removeRowId = await confirmDeckReplacement(
            context,
            next,
            card,
            preview: (art) => _deckArtPreview(art, widget.artPreviewBuilder),
            openLiga: widget.open == null ? null : _openLigaCard,
          );
          if (removeRowId == null || !_stillStored(deck)) return;
        }
        next = applyDeckCardAddition(next, card, removeRowId: removeRowId);
      }
      if (_stillStored(deck)) await _saveCardsWithUndo(deck, next);
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  /// Entry point from the separate Cartas tab. No second network search:
  /// the user selects an exact deck and operation for the known card.
  Future<void> useSearchedCard(MesaCardArt card) async {
    if (_busy || _loadFailed || !mounted) return;
    if (_decks.isEmpty) {
      _message('Crie um deck em Meus decks primeiro.');
      return;
    }
    final target = await showDialog<LocalDeck>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Usar ${card.name} em qual deck?'),
        content: SizedBox(
          width: 400,
          height: 300,
          child: ListView(
            children: [
              for (final deck in _decks)
                ListTile(
                  title: Text(deck.name),
                  subtitle: Text('${deck.count} cartas'),
                  onTap: () => Navigator.pop(dialogContext, deck),
                ),
            ],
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
    if (!mounted || target == null || !_stillStored(target)) return;
    final replace = await _chooseAddOperation(
      target,
      card.name,
      consideringCard: card,
    );
    if (replace == null || !_stillStored(target)) return;
    await _applyCardSelection(target, [card], replace: replace);
  }

  Future<bool?> _chooseAddOperation(
    LocalDeck target,
    String label, {
    MesaCardArt? consideringCard,
  }) => showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(target.name),
      content: Text(label),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancelar'),
        ),
        if (consideringCard != null)
          OutlinedButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              if (!_stillStored(target)) return;
              try {
                final next = target.addConsidering(consideringCard);
                if (identical(next, target)) {
                  _message('Carta já está em avaliação.');
                } else {
                  await _replace(next);
                }
              } on FormatException catch (error) {
                _message(error.message);
              }
            },
            child: const Text('Guardar para avaliar'),
          ),
        OutlinedButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Trocar carta'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Adicionar'),
        ),
      ],
    ),
  );

  Future<void> _addConsidering(LocalDeck deck, {MesaCardArt? candidate}) async {
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    final card =
        candidate ??
        await showDialog<MesaCardArt>(
          context: context,
          builder: (_) => _DeckCardSearch(
            catalog: _catalog,
            preview: (art) =>
                _deckArtPreview(art, widget.artPreviewBuilder, thumbnail: true),
            openLiga: widget.open == null ? null : _openLigaCard,
            captureCard: widget.captureCard,
          ),
        );
    if (card == null || !_isCurrent(deck)) return;
    try {
      final next = deck.addConsidering(card);
      if (identical(next, deck)) {
        _message('Carta já está em avaliação.');
        return;
      }
      await _replace(next);
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _moveConsidering(LocalDeck deck, DeckCard row) async {
    if (!_isCurrent(deck)) return;
    try {
      String? removeRowId;
      final replace = deck.count >= recommendedCommanderDeckSize
          ? await _chooseAddOperation(deck, row.card.name)
          : false;
      if (replace == null || !mounted || !_isCurrent(deck)) return;
      if (replace) {
        removeRowId = await confirmDeckReplacement(
          context,
          deck,
          row.card,
          preview: (art) => _deckArtPreview(art, widget.artPreviewBuilder),
          openLiga: widget.open == null ? null : _openLigaCard,
        );
        if (removeRowId == null || !_isCurrent(deck)) return;
      }
      final expected = DeckLibrary.encodeState(_library);
      Map<String, int> withdrawals = const {};
      if ((row.owned ?? 0) > 0 && _binderAvailable(row.card) > 0) {
        // Moving one copy also moves at most one existing owned annotation.
        final choice = await _askBinderWithdrawal(row, 1);
        if (choice == null ||
            !_isCurrent(deck) ||
            DeckLibrary.encodeState(_library) != expected) {
          return;
        }
        withdrawals = choice;
      }
      final state = moveConsideringWithBinder(
        _library,
        deck.id,
        row.id,
        removeRowId: removeRowId,
        withdrawals: withdrawals,
      );
      final after = state.decks.firstWhere((item) => item.id == deck.id);
      if (withdrawals.isEmpty) {
        await _saveCardsWithUndo(deck, after);
      } else {
        // A deck-only undo would leave the withdrawn physical copy missing
        // from the Binder. Commit both in one CAS and do not offer that undo.
        await _commit(state.decks, binder: state.binder);
        if (mounted &&
            _stillStored(after) &&
            _decks.any((item) => identical(item, after))) {
          setState(() => _lastCardUndo = null);
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          _message(
            'Carta movida e retirada do fichário. Operação sem desfazer.',
          );
        }
      }
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _removeConsidering(LocalDeck deck, DeckCard row) async {
    if (!_isCurrent(deck)) return;
    try {
      await _replace(deck.removeConsidering(row.id));
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _refreshTokens(LocalDeck deck) async {
    if (!_isCurrent(deck) || _tokenRefresh) return;
    setState(() => _tokenRefresh = true);
    try {
      final hasLegacy = deck.cards.any(
        (row) => row.card.tokenReferences == null,
      );
      final confirmed = await _importCatalog.completeAnalysis(
        deck,
        tokensOnly: true,
        stillCurrent: () => _isCurrent(deck),
      );
      if (!_isCurrent(deck)) return;
      final enriched = deck.withAnalysisMetadata(confirmed);
      final known = <String, CardTokenReference>{
        for (final token in deriveDeckTokens(enriched))
          if (token.token.hasDetails) token.token.id: token.token,
      };
      // If the legacy lookup made no progress, stop rather than issuing
      // another catalog request after a possible network failure.
      if (!hasLegacy || confirmed.isNotEmpty) {
        try {
          final fetched = await _importCatalog.tokenDetails(
            deriveDeckTokens(enriched)
                .where((row) => !known.containsKey(row.token.id))
                .map((row) => row.token.id),
            stillCurrent: () => _isCurrent(deck),
          );
          known.addAll(fetched);
        } catch (_) {
          if (!_isCurrent(deck)) return;
          // Persist confirmed relationships even if the optional detail
          // request fails or is rate-limited. Do not retry automatically.
          if (!identical(enriched, deck)) await _replace(enriched);
          if (mounted) {
            _message('Fichas atualizadas parcialmente. Tente mais tarde.');
          }
          return;
        }
      }
      if (!_isCurrent(deck)) return;
      final next = enriched.withAnalysisMetadata({
        for (final row in enriched.cards)
          row.id: row.card.withTokenDetails(known),
      });
      if (!identical(next, deck)) await _replace(next);
    } catch (_) {
      if (_isCurrent(deck)) _message('Não foi possível atualizar as fichas.');
    } finally {
      if (mounted) setState(() => _tokenRefresh = false);
    }
  }

  Widget _tokensSection(LocalDeck deck) {
    final tokens = deriveDeckTokens(deck);
    final unknown = deck.cards
        .where((row) => row.card.tokenReferences == null)
        .length;
    return _listSection(deck, 'tokens', 'Tokens (${tokens.length})', [
      const Text(
        'Fichas produzidas pelas cartas do deck ativo. Não contam no deck.',
      ),
      if (unknown > 0) Text('$unknown cartas ainda sem dados de fichas.'),
      if (unknown > 0 || tokens.any((row) => !row.token.hasDetails))
        OutlinedButton.icon(
          onPressed: _busy || _tokenRefresh ? null : () => _refreshTokens(deck),
          icon: const Icon(Icons.refresh),
          label: const Text('Atualizar fichas'),
        ),
      if (_tokenRefresh) const LinearProgressIndicator(),
      if (tokens.isEmpty && unknown == 0)
        const Text('Nenhuma ficha relacionada encontrada.'),
      for (final item in tokens)
        ListTile(
          key: ValueKey('deck-token-${item.token.id}'),
          leading: item.token.thumbnail == null
              ? const Icon(Icons.style_outlined)
              : SizedBox(
                  width: 40,
                  child: Image.network(
                    item.token.thumbnail.toString(),
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    cacheWidth: 144,
                    errorBuilder: (_, _, _) => const Icon(Icons.style_outlined),
                  ),
                ),
          title: Text(item.token.name),
          subtitle: Text('Produzida por: ${item.producers.join(', ')}'),
          onTap: () => showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(item.token.name),
              scrollable: true,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item.token.preview case final preview?)
                    Image.network(
                      preview.toString(),
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      cacheWidth: 360,
                      errorBuilder: (_, _, _) =>
                          const Icon(Icons.style_outlined),
                    ),
                  Text(item.token.type),
                  if (item.token.oracleText case final text?) Text(text),
                  Text('Produzida por: ${item.producers.join(', ')}'),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Fechar'),
                ),
              ],
            ),
          ),
        ),
    ]);
  }

  Widget _consideringSection(LocalDeck deck) => _listSection(
    deck,
    'considering',
    'Em avaliação (${deck.consideringCount})',
    [
      const Text('Cartas em avaliação, fora do deck ativo.'),
      OutlinedButton.icon(
        onPressed: _busy ? null : () => _addConsidering(deck),
        icon: const Icon(Icons.search),
        label: const Text('Guardar para avaliar'),
      ),
      for (final row in _sortedRows(deck.considering.where(_visibleRow)))
        Column(
          key: ValueKey('considering-${row.id}'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              leading: SizedBox(
                width: 44,
                height: 60,
                child: _deckArtPreview(
                  row.displayedArt,
                  widget.artPreviewBuilder,
                  thumbnail: true,
                ),
              ),
              title: Text(row.card.name),
              subtitle: Text('${row.quantity} × ${row.card.typeLine ?? ''}'),
              onTap: _busy
                  ? null
                  : () => _cardDetails(deck, row, considering: true),
            ),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _moveConsidering(deck, row),
                  icon: const Icon(Icons.playlist_add),
                  label: const Text('Mover para o deck'),
                ),
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  onPressed: _busy ? null : () => _removeConsidering(deck, row),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remover da avaliação'),
                ),
                if (widget.open != null)
                  TextButton.icon(
                    onPressed: () => _openLigaCard(row.card),
                    icon: const Icon(Icons.local_offer_outlined),
                    label: const Text('Ver na LigaMagic'),
                  ),
              ],
            ),
          ],
        ),
    ],
  );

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
        openLiga: widget.open == null ? null : () => _openLigaCard(row.card),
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

  bool _canRemove(LocalDeck deck, DeckCard row) =>
      !deck.commanderRowIds.contains(row.id);

  Future<void> _chooseRowsToRemove(LocalDeck deck) async {
    if (!_isCurrent(deck)) return;
    final selection = await showDialog<({Set<String> rowIds, bool oneCopy})>(
      context: context,
      builder: (_) => _DeckRemoveSelection(
        deck: deck,
        rows: _sortedRows(deck.cards),
        reserve: _sortedRows(deck.sideboard),
      ),
    );
    if (selection != null) {
      await _removeRows(deck, selection.rowIds, oneCopy: selection.oneCopy);
    }
  }

  Future<void> _removeRows(
    LocalDeck deck,
    Set<String> selection, {
    bool oneCopy = false,
  }) async {
    if (!_isCurrent(deck) || selection.isEmpty) return;
    final LocalDeck next;
    try {
      next = deck.removeRows(selection, oneCopy: oneCopy);
    } on FormatException catch (error) {
      _message(error.message);
      return;
    }
    final removed = [
      ...deck.cards,
      ...deck.sideboard,
    ].where((row) => selection.contains(row.id)).toList();
    final copies = removed.fold(
      0,
      (sum, row) => sum + (oneCopy ? 1 : row.quantity),
    );
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remover cartas?'),
        content: Text(
          'Remover ${removed.length} ${removed.length == 1 ? 'carta' : 'cartas'} '
          '($copies ${copies == 1 ? 'cópia' : 'cópias'}) do deck e da reserva? '
          'O comandante será mantido.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_outline),
            label: const Text('Remover'),
          ),
        ],
      ),
    );
    if (confirm != true || !_isCurrent(deck)) return;
    await _replace(next);
    // The save must have been confirmed, not just optimistic.
    if (!mounted || !_isCurrent(next) || !identical(_deck, next)) return;
    showMiaugicNotice(
      context,
      '$copies ${copies == 1 ? 'cópia removida' : 'cópias removidas'}.',
      duration: const Duration(seconds: 4),
      action: SnackBarAction(
        label: 'Desfazer',
        onPressed: () => _undoRemoval(deck, next),
      ),
    );
  }

  Future<void> _undoRemoval(LocalDeck before, LocalDeck after) async {
    if (!_isCurrent(after) || !identical(_deck, after)) {
      _message('O deck mudou. A remoção não pode mais ser desfeita.');
      return;
    }
    // Restore only this immediately preceding edit, at a new revision.
    // DeckLibrary.save still compares the full persisted library.
    await _replace(
      LocalDeck(
        id: after.id,
        name: before.name,
        revision: after.revision + 1,
        commanderRowId: before.commanderRowId,
        partnerRowId: before.partnerRowId,
        cards: before.cards,
        sideboard: before.sideboard,
        considering: before.considering,
      ),
    );
  }

  /// Undo only a confirmed local addition or exchange. The entire previous
  /// deck is restored (including row IDs, owned counts, role overrides and
  /// alternate art), but the revision always advances to invalidate stale UI.
  Future<void> _saveCardsWithUndo(LocalDeck before, LocalDeck after) async {
    if (!_stillStored(before) ||
        after.id != before.id ||
        after.revision <= before.revision) {
      return;
    }
    await _replace(after);
    if (!mounted ||
        !_stillStored(after) ||
        !_decks.any((deck) => identical(deck, after))) {
      return;
    }
    final snapshot = DeckUndoSnapshot(before, after);
    setState(() => _lastCardUndo = snapshot);
    showMiaugicNotice(
      context,
      'Alteração do deck salva.',
      duration: const Duration(seconds: 4),
      action: SnackBarAction(
        label: 'Desfazer',
        onPressed: () => _undoCardsEdit(snapshot),
      ),
    );
  }

  bool _canUndoCards(LocalDeck deck) =>
      _lastCardUndo?.matches(deck) == true && _stillStored(deck);

  Future<void> _undoCardsEdit(DeckUndoSnapshot snapshot) async {
    final after = snapshot.after;
    if (!identical(_lastCardUndo, snapshot) ||
        !_stillStored(after) ||
        !_decks.any(snapshot.matches)) {
      _message('O deck mudou. A alteração não pode mais ser desfeita.');
      return;
    }
    final restored = snapshot.restore(after);
    await _replace(restored);
    if (mounted && _decks.any((deck) => identical(deck, restored))) {
      setState(() => _lastCardUndo = null);
    }
  }

  Future<void> _copyEdhrec(LocalDeck deck) async {
    if (!_isCurrent(deck) || deck.commanders.isEmpty) return;
    final text = edhrecActiveDeckText(deck);
    if (text.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: text));
      _message('Lista principal copiada. Informe o comandante no EDHREC.');
    } catch (_) {
      _message('Não foi possível copiar a lista.');
    }
  }

  Future<void> _openEdhrec() async {
    final open = widget.open;
    if (open == null) return;
    try {
      if (!await open(edhrecRecsUrl)) {
        _message('Não foi possível abrir o EDHREC.');
      }
    } catch (_) {
      _message('Não foi possível abrir o EDHREC.');
    }
  }

  Future<void> _openLigaCard(MesaCardArt card) async {
    final open = widget.open;
    if (open == null) return;
    try {
      if (!await open(ligaMagicCardUrl(card.catalogName))) {
        _message('Não foi possível abrir a LigaMagic.');
      }
    } catch (_) {
      _message('Não foi possível abrir a LigaMagic.');
    }
  }

  Future<void> _editOwned(LocalDeck deck, DeckCard row) async {
    if (!_isCurrent(deck)) return;
    final owned = row.owned ?? 0;
    int? value;
    if (row.quantity == 1) {
      value = owned == 1 ? 0 : 1;
    } else {
      var input = '$owned';
      value = await showDialog<int>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) {
            final quantity = int.tryParse(input.trim());
            final valid =
                quantity != null && quantity >= 0 && quantity <= row.quantity;
            return AlertDialog(
              title: const Text('Quantas cópias você tem?'),
              content: TextFormField(
                key: const Key('deck-owned-quantity'),
                initialValue: input,
                keyboardType: TextInputType.number,
                maxLength: 3,
                decoration: InputDecoration(
                  labelText: 'De 0 a ${row.quantity}',
                  errorText: valid ? null : 'Quantidade inválida.',
                ),
                onChanged: (text) => update(() => input = text),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: valid
                      ? () {
                          final latest = int.tryParse(input.trim());
                          if (latest == null ||
                              latest < 0 ||
                              latest > row.quantity) {
                            return;
                          }
                          Navigator.pop(dialogContext, latest);
                        }
                      : null,
                  child: const Text('Salvar quantidade'),
                ),
              ],
            );
          },
        ),
      );
    }
    if (value == null || !_isCurrent(deck) || row.owned == value) return;
    final expected = DeckLibrary.encodeState(_library);
    final increase = value - owned;
    Map<String, int> withdrawals = const {};
    if (increase > 0 &&
        !deck.considering.any((entry) => entry.id == row.id) &&
        _binderAvailable(row.card) > 0) {
      final choice = await _askBinderWithdrawal(row, increase);
      if (choice == null ||
          !_isCurrent(deck) ||
          DeckLibrary.encodeState(_library) != expected) {
        return;
      }
      withdrawals = choice;
    }
    try {
      final next = _library.setDeckOwned(
        deck.id,
        row.id,
        value,
        withdrawals: withdrawals,
      );
      await _commit(next.decks, binder: next.binder);
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _replaceWithSearch(LocalDeck deck, DeckCard row) async {
    if (!_isCurrent(deck) || !_canRemove(deck, row)) return;
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    final incoming = await showDialog<MesaCardArt>(
      context: context,
      builder: (_) => _DeckCardSearch(
        catalog: _catalog,
        preview: (art) =>
            _deckArtPreview(art, widget.artPreviewBuilder, thumbnail: true),
        openLiga: widget.open == null ? null : _openLigaCard,
        captureCard: widget.captureCard,
      ),
    );
    if (incoming == null || !_isCurrent(deck)) return;
    await _compareCandidate(deck, row, incoming, canSwap: true);
  }

  Future<void> _showSimilar(
    LocalDeck deck,
    DeckCard row, {
    required bool canSwap,
  }) async {
    if (!_isCurrent(deck)) return;
    Future<({List<MesaCardArt> cards, Object? error})> load() async {
      try {
        final cards = await _catalog.similarCards(
          row.card,
          commanderColors: deck.commanderColorIdentity,
        );
        return (cards: cards, error: null);
      } catch (error) {
        return (cards: const <MesaCardArt>[], error: error);
      }
    }

    final future = load();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Parecidas com ${row.card.name}'),
        content: SizedBox(
          width: 360,
          height: (MediaQuery.sizeOf(dialogContext).height * .42)
              .clamp(120.0, 360.0)
              .toDouble(),
          child: FutureBuilder<({List<MesaCardArt> cards, Object? error})>(
            future: future,
            builder: (_, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              final error = snapshot.data?.error ?? snapshot.error;
              if (error != null) {
                return Text(
                  error is MesaArtSearchProblem
                      ? error.message
                      : 'Não foi possível buscar cartas parecidas.',
                );
              }
              final known = {
                ...deck.cards.map((row) => row.key),
                ...deck.sideboard.map((row) => row.key),
              };
              final results = (snapshot.data?.cards ?? const <MesaCardArt>[])
                  .where((card) => !known.contains(deckCatalogKey(card)))
                  .toList();
              if (results.isEmpty) {
                return const Text(
                  'Nenhuma carta parecida encontrada fora do deck e da reserva.',
                );
              }
              return ListView(
                children: [
                  Text('${results.length} cartas parecidas exibidas'),
                  const Text(
                    'Sugestões aproximadas por tipo, cores e texto do catálogo.',
                  ),
                  for (final card in results)
                    ListTile(
                      leading: SizedBox(
                        width: 40,
                        height: 56,
                        child: _deckArtPreview(card, widget.artPreviewBuilder),
                      ),
                      title: Text(card.name),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(card.typeLine ?? ''),
                          Text(_candidateRoleSummary(card)),
                        ],
                      ),
                      onTap: () async {
                        // Keep the result route and its scroll position when
                        // the comparison is cancelled; no second catalog query.
                        await _compareCandidate(
                          deck,
                          row,
                          card,
                          canSwap: canSwap,
                        );
                        if (!_isCurrent(deck) &&
                            dialogContext.mounted &&
                            ModalRoute.of(dialogContext)?.isCurrent == true) {
                          Navigator.pop(dialogContext);
                        }
                      },
                    ),
                ],
              );
            },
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

  String _candidateRoleSummary(MesaCardArt card) {
    final roles = estimatedRoles(card);
    if (roles == null) return 'Funções: sem dados';
    return roles.isEmpty
        ? 'Funções: nenhuma identificada'
        : roles.map(deckAnalysisRoleLabel).join(' · ');
  }

  Future<void> _compareCandidate(
    LocalDeck deck,
    DeckCard row,
    MesaCardArt incoming, {
    required bool canSwap,
  }) async {
    if (!_isCurrent(deck)) return;
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Comparar cartas'),
        scrollable: true,
        content: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final candidate in [row.card, incoming])
              Expanded(
                child: Column(
                  children: [
                    Text(candidate.name),
                    AspectRatio(
                      aspectRatio: 63 / 88,
                      child: _deckArtPreview(
                        identical(candidate, row.card)
                            ? row.displayedArt
                            : candidate,
                        widget.artPreviewBuilder,
                      ),
                    ),
                    Text(candidate.typeLine ?? ''),
                    if (identical(candidate, row.card))
                      _roleDetails(
                        row.card,
                        row.functionalRoles,
                        manual: row.manualRoles != null,
                      )
                    else
                      Text(_candidateRoleSummary(candidate)),
                    if (candidate.oracleId != null)
                      TextButton(
                        onPressed: () => showStandaloneCardArt(
                          dialogContext,
                          card: candidate,
                          catalog: _catalog,
                          previewBuilder: widget.artPreviewBuilder,
                          imageProvider: widget.artImageProvider,
                          openLiga: widget.open == null
                              ? null
                              : () => _openLigaCard(candidate),
                        ),
                        child: const Text('Outras artes'),
                      ),
                    if (widget.open != null)
                      TextButton(
                        onPressed: () => _openLigaCard(candidate),
                        child: const Text('Ver na LigaMagic'),
                      ),
                  ],
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'considering'),
            child: const Text('Em avaliação'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'add'),
            child: const Text('Adicionar ao deck'),
          ),
          if (canSwap && row.key != deckCatalogKey(incoming))
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, 'swap'),
              child: const Text('Trocar uma cópia'),
            ),
        ],
      ),
    );
    if (action == null || !_isCurrent(deck)) return;
    try {
      if (action == 'swap') {
        await _saveCardsWithUndo(
          deck,
          applyDeckCardAddition(deck, incoming, removeRowId: row.id),
        );
      } else if (action == 'add') {
        await _change(deck, incoming, 1);
      } else if (action == 'considering') {
        await _addConsidering(deck, candidate: incoming);
      }
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _editRoles(LocalDeck deck, DeckCard row) async {
    if (!_isCurrent(deck)) return;
    final selected = <String>{
      ...?row.functionalRoles?.where(cardFunctionalRoleKeys.contains),
    };
    final result = await showDialog<({List<String>? roles})>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Funções da carta'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Salve funções manuais, mesmo sem nenhuma selecionada, ou restaure a classificação automática. As funções novas de exibição são exclusivamente automáticas.',
              ),
              for (final role in cardFunctionalRoleKeys)
                CheckboxListTile(
                  key: ValueKey('deck-edit-role-$role'),
                  title: Text(deckAnalysisRoleLabel(role)),
                  value: selected.contains(role),
                  onChanged: (checked) => update(() {
                    if (checked == true) {
                      selected.add(role);
                    } else {
                      selected.remove(role);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            TextButton(
              key: const Key('deck-roles-auto'),
              onPressed: () => Navigator.pop(dialogContext, (roles: null)),
              child: const Text('Restaurar automático'),
            ),
            FilledButton(
              key: const Key('deck-roles-save'),
              onPressed: () => Navigator.pop(dialogContext, (
                roles: cardFunctionalRoleKeys.where(selected.contains).toList(),
              )),
              child: const Text('Salvar funções'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !_isCurrent(deck)) return;
    try {
      final next = deck.setManualRoles(row.id, result.roles);
      if (!identical(next, deck)) await _replace(next);
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<void> _editNote(LocalDeck deck, DeckCard row) async {
    if (!_isCurrent(deck)) return;
    var input = row.note ?? '';
    String? error;
    final value = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Comentar carta'),
          scrollable: true,
          content: TextFormField(
            key: const Key('deck-note-text'),
            initialValue: input,
            keyboardType: TextInputType.multiline,
            maxLength: DeckCard.maxNoteLength,
            minLines: 3,
            maxLines: 6,
            decoration: InputDecoration(
              labelText: 'Comentário',
              errorText: error,
            ),
            onChanged: (text) => update(() {
              input = text;
              error = null;
            }),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  Navigator.pop(dialogContext, DeckCard.validateNote(input));
                } on FormatException catch (problem) {
                  update(() => error = problem.message);
                }
              },
              child: const Text('Salvar comentário'),
            ),
          ],
        ),
      ),
    );
    if (value == null || !_isCurrent(deck)) return;
    try {
      final next = deck.setNote(row.id, value);
      if (!identical(next, deck)) await _replace(next);
    } on FormatException catch (problem) {
      _message(problem.message);
    }
  }

  Future<void> _cardDetails(
    LocalDeck deck,
    DeckCard selected, {
    bool reserve = false,
    bool considering = false,
  }) async {
    final open = widget.open;
    var working = false;
    await showDialog<void>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (dialogContext, update) {
          final live = _deck;
          final rows = live != null && live.id == deck.id
              ? (considering
                    ? live.considering
                    : reserve
                    ? live.sideboard
                    : live.cards)
              : const <DeckCard>[];
          DeckCard? found;
          for (final candidate in rows) {
            if (candidate.id == selected.id) found = candidate;
          }
          final row = found;
          if (row == null || live == null || _loadFailed) {
            return AlertDialog(
              title: const Text('Carta indisponível'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Fechar'),
                ),
              ],
            );
          }
          final locked = working || _busy;
          Future<void> edit(Future<void> Function() action) async {
            if (working ||
                _busy ||
                _loadFailed ||
                _deck?.id != live.id ||
                _deck?.revision != live.revision) {
              return;
            }
            update(() => working = true);
            try {
              await action();
            } finally {
              if (dialogContext.mounted) {
                update(() => working = false);
              }
            }
          }

          final theme = Theme.of(dialogContext);
          final colors = theme.colorScheme;
          final isCommander = live.commanderRowIds.contains(row.id);
          final canRemove = _canRemove(live, row);
          final meta = [
            if (row.card.editionName case final edition?) edition,
            if (row.card.typeLine case final type?) type,
          ].join(' · ');
          final hasMenu = !considering || canRemove;
          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 20,
            ),
            titlePadding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
            contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            title: Row(
              children: [
                Expanded(
                  child: Text(
                    row.card.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (hasMenu)
                  PopupMenuButton<String>(
                    key: const Key('deck-detail-actions-menu'),
                    tooltip: 'Mais opções da carta',
                    enabled: !locked,
                    icon: const Icon(Icons.more_vert),
                    onSelected: (value) async {
                      if (value == 'commander') {
                        await edit(() => _setCommanderDesignation(live, row));
                      } else if (value == 'partner') {
                        await edit(() => _chooseSecondCommander(live, row));
                      } else if (value == 'remove') {
                        Navigator.pop(dialogContext);
                        if (considering) {
                          await _removeConsidering(live, row);
                        } else {
                          await _removeRows(live, {row.id});
                        }
                      }
                    },
                    itemBuilder: (_) => [
                      if (!reserve &&
                          !considering &&
                          (isCommander || isDeckCommanderCandidate(row)))
                        PopupMenuItem<String>(
                          key: const Key('deck-detail-commander'),
                          value: 'commander',
                          child: Row(
                            children: [
                              const Icon(Icons.shield_outlined),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  isCommander
                                      ? 'Tirar comandante'
                                      : 'Definir comandante',
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (!reserve &&
                          !considering &&
                          isDeckCommanderCandidate(row) &&
                          live.commander != null &&
                          !isCommander)
                        PopupMenuItem<String>(
                          key: const Key('deck-detail-partner'),
                          value: 'partner',
                          child: Row(
                            children: [
                              const Icon(Icons.group_add_outlined),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  live.partnerRowId == null
                                      ? 'Definir segundo comandante'
                                      : 'Trocar segundo comandante',
                                ),
                              ),
                            ],
                          ),
                        ),
                      PopupMenuItem<String>(
                        key: const Key('deck-detail-remove'),
                        value: 'remove',
                        enabled: canRemove,
                        child: Row(
                          children: [
                            Icon(
                              Icons.delete_outline,
                              color: canRemove ? colors.error : null,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                considering
                                    ? 'Remover da avaliação'
                                    : 'Remover todas as cópias',
                                style: TextStyle(
                                  color: canRemove ? colors.error : null,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            content: SizedBox(
              width: 380,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: (MediaQuery.sizeOf(dialogContext).height * .38)
                          .clamp(200.0, 360.0)
                          .toDouble(),
                      child: Center(
                        child: GestureDetector(
                          onTap: () => showHighResCardViewer(
                            dialogContext,
                            name: row.card.name,
                            url:
                                (row.displayedArt.cardPreview ??
                                        row.displayedArt.image)
                                    .toString(),
                            subtitle: meta.isEmpty ? null : meta,
                          ),
                          child: CardArtFrame(
                            child: _deckArtPreview(
                              row.displayedArt,
                              widget.artPreviewBuilder,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        meta,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (_binderAvailable(row.card) > 0)
                      Text(
                        'Na coleção: ${_binderAvailable(row.card)}',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    if (row.alternateArt != null)
                      Text(
                        'Arte escolhida separadamente da edição da carta.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if ((row.owned ?? 0) == row.quantity)
                          FilledButton.icon(
                            key: const Key('deck-owned-toggle'),
                            onPressed: locked
                                ? null
                                : () => edit(() => _editOwned(live, row)),
                            icon: const Icon(Icons.check),
                            label: const Text('Tenho a carta'),
                          )
                        else
                          OutlinedButton.icon(
                            key: const Key('deck-owned-toggle'),
                            onPressed: locked
                                ? null
                                : () => edit(() => _editOwned(live, row)),
                            icon: const Icon(Icons.inventory_2_outlined),
                            label: const Text('Marcar que tenho'),
                          ),
                        IconButton.outlined(
                          key: const Key('deck-note-edit'),
                          tooltip: 'Comentar carta',
                          style: IconButton.styleFrom(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          onPressed: locked
                              ? null
                              : () => edit(() => _editNote(live, row)),
                          icon: const Icon(Icons.chat_bubble_outline),
                        ),
                        if (!considering)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip:
                                    'Remover uma cópia de ${row.card.name}',
                                visualDensity: VisualDensity.compact,
                                onPressed:
                                    locked || (!canRemove && row.quantity == 1)
                                    ? null
                                    : () => edit(
                                        () => reserve
                                            ? _changeReserve(live, row, -1)
                                            : _change(live, row.card, -1),
                                      ),
                                icon: const Icon(Icons.remove_circle_outline),
                              ),
                              Text('${row.quantity}'),
                              IconButton(
                                tooltip:
                                    'Adicionar uma cópia de ${row.card.name}',
                                visualDensity: VisualDensity.compact,
                                onPressed: locked
                                    ? null
                                    : () => edit(
                                        () => reserve
                                            ? _changeReserve(live, row, 1)
                                            : _change(live, row.card, 1),
                                      ),
                                icon: const Icon(Icons.add_circle_outline),
                              ),
                            ],
                          ),
                      ],
                    ),
                    if (row.quantity > 1)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '${row.owned ?? 0} de ${row.quantity} cópias em mãos',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (row.note case final note? when note.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          note,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    if (!considering && !canRemove)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Tire a carta da função de comandante antes de removê-la.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    const Divider(height: 20),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _roleDetails(
                          row.card,
                          row.functionalRoles,
                          manual: row.manualRoles != null,
                        ),
                        TextButton.icon(
                          key: const Key('deck-manual-roles'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: locked
                              ? null
                              : () => edit(() => _editRoles(live, row)),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('Editar funções'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        if (considering)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: locked
                                ? null
                                : () async {
                                    Navigator.pop(dialogContext);
                                    await _moveConsidering(live, row);
                                  },
                            icon: const Icon(Icons.playlist_add),
                            label: const Text('Mover para o deck'),
                          ),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: locked
                              ? null
                              : () => edit(() => _chooseArt(live, row)),
                          icon: const Icon(Icons.image_outlined),
                          label: Text(
                            row.alternateArt == null || considering
                                ? 'Outras artes'
                                : 'Arte escolhida',
                          ),
                        ),
                        TextButton.icon(
                          key: const Key('deck-similar'),
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                          ),
                          onPressed: locked
                              ? null
                              : () => edit(
                                  () => _showSimilar(
                                    live,
                                    row,
                                    canSwap:
                                        !reserve && !considering && canRemove,
                                  ),
                                ),
                          icon: const Icon(Icons.compare_arrows),
                          label: const Text('Cartas parecidas'),
                        ),
                        if (!reserve && !considering && canRemove)
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: locked
                                ? null
                                : () =>
                                      edit(() => _replaceWithSearch(live, row)),
                            icon: const Icon(Icons.swap_horiz),
                            label: const Text('Trocar carta'),
                          ),
                      ],
                    ),
                    const Divider(height: 20),
                    Text(
                      'Preços da carta original',
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(height: 8),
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
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 8,
                                  ),
                                ),
                                onPressed: locked || open == null
                                    ? null
                                    : () => showMypCardsPopup(
                                        dialogContext,
                                        card: row.card,
                                        open: open,
                                      ),
                                icon: const Icon(Icons.storefront_outlined),
                                label: const Text('MYP Cards\nConsultar'),
                              ),
                            ),
                            SizedBox(
                              width: width,
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 8,
                                  ),
                                ),
                                onPressed: locked || open == null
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
                                icon: const Icon(Icons.sell_outlined),
                                label: const Text('LigaMagic\nConsultar'),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                    if (open != null &&
                        confirmedMypCardProduct(row.card) != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: locked
                              ? null
                              : () async {
                                  final product = confirmedMypCardProduct(
                                    row.card,
                                  );
                                  if (product != null) await open(product.page);
                                },
                          child: const Text('Ver no MYP Cards'),
                        ),
                      ),
                    const SizedBox(height: 6),
                    Text(
                      'O link abre a carta original pelo nome; escolha a edição no site. '
                      'Consulte cada fonte quando quiser. Nenhum preço é estimado aqui.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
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
              if (open != null)
                TextButton.icon(
                  key: const Key('deck-detail-liga-link'),
                  onPressed: locked ? null : () => _openLigaCard(row.card),
                  icon: const Icon(Icons.open_in_new),
                  label: const Text('Ver na LigaMagic'),
                ),
            ],
          );
        },
      ),
    );
    if (mounted) setState(() {});
  }

  Widget _rowMenu(LocalDeck deck, DeckCard row, {required bool reserve}) {
    final canRemove = _canRemove(deck, row);
    final isCommander = deck.commanderRowIds.contains(row.id);
    final errorColor = Theme.of(context).colorScheme.error;
    PopupMenuItem<_RowMenuAction> item(
      _RowMenuAction value,
      IconData icon,
      String label, {
      Key? key,
      bool enabled = true,
      bool destructive = false,
    }) {
      final color = destructive && enabled ? errorColor : null;
      return PopupMenuItem<_RowMenuAction>(
        key: key,
        value: value,
        enabled: enabled,
        child: Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label, style: TextStyle(color: color)),
            ),
          ],
        ),
      );
    }

    return PopupMenuButton<_RowMenuAction>(
      key: ValueKey('deck-row-menu-${row.id}'),
      tooltip: 'Mais opções de ${row.card.name}',
      enabled: !_busy,
      icon: const Icon(Icons.more_vert),
      onSelected: (action) async {
        if (_busy) return;
        switch (action) {
          case _RowMenuAction.details:
            await _cardDetails(deck, row, reserve: reserve);
            return;
          case _RowMenuAction.art:
            await _chooseArt(deck, row);
            return;
          case _RowMenuAction.commander:
            await _setCommanderDesignation(deck, row);
            return;
          case _RowMenuAction.partner:
            await _chooseSecondCommander(deck, row);
            return;
          case _RowMenuAction.removeAll:
            if (canRemove) await _removeRows(deck, {row.id});
            return;
        }
      },
      itemBuilder: (_) => [
        item(
          _RowMenuAction.details,
          Icons.info_outline,
          'Detalhes e preços',
          key: ValueKey('deck-row-details-${row.id}'),
        ),
        item(
          _RowMenuAction.art,
          Icons.image_outlined,
          row.alternateArt == null ? 'Outras artes' : 'Arte escolhida',
          key: ValueKey('deck-row-art-${row.id}'),
        ),
        if (!reserve && (isCommander || isDeckCommanderCandidate(row)))
          item(
            _RowMenuAction.commander,
            Icons.shield_outlined,
            isCommander ? 'Tirar comandante' : 'Definir comandante',
            key: ValueKey('deck-row-commander-${row.id}'),
          ),
        if (!reserve &&
            deck.commander != null &&
            !isCommander &&
            isDeckCommanderCandidate(row))
          item(
            _RowMenuAction.partner,
            Icons.group_add_outlined,
            deck.partnerRowId == null
                ? 'Definir segundo comandante'
                : 'Trocar segundo comandante',
            key: ValueKey('deck-row-partner-${row.id}'),
          ),
        item(
          _RowMenuAction.removeAll,
          Icons.delete_outline,
          'Remover todas as cópias',
          key: ValueKey('deck-row-remove-${row.id}'),
          enabled: canRemove,
          destructive: true,
        ),
      ],
    );
  }

  void _toggleSelection(String rowId) {
    setState(() {
      if (!_selectedRowIds.remove(rowId)) _selectedRowIds.add(rowId);
      if (_selectedRowIds.isEmpty) _selecting = false;
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selectedRowIds.clear();
    });
  }

  Future<void> _bulkSetOwned(LocalDeck deck, {required bool owned}) async {
    if (!_isCurrent(deck) || _selectedRowIds.isEmpty) return;
    final ids = Set<String>.from(_selectedRowIds);
    var next = deck;
    for (final row in [...deck.cards, ...deck.sideboard]) {
      if (ids.contains(row.id)) {
        next = next.setOwned(row.id, owned ? row.quantity : 0);
      }
    }
    if (identical(next, deck)) {
      _exitSelection();
      return;
    }
    await _replace(next);
    if (mounted) {
      _exitSelection();
      _message(
        owned
            ? 'Cartas selecionadas marcadas como Tenho.'
            : 'Cartas selecionadas marcadas como Falta.',
      );
    }
  }

  Widget _selectionBar(LocalDeck deck) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final allRows = [...deck.cards, ...deck.sideboard];
    final validSelected = allRows
        .where((row) => _selectedRowIds.contains(row.id))
        .toList();
    final mainIds = mainDeckSelectionIds(deck);
    final allSelected =
        mainIds.isNotEmpty &&
        _selectedRowIds.length == mainIds.length &&
        _selectedRowIds.containsAll(mainIds);
    final removable = validSelected
        .where((row) => _canRemove(deck, row))
        .map((row) => row.id)
        .toSet();
    return Container(
      key: const Key('deck-selection-bar'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 8),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${validSelected.length} ${validSelected.length == 1 ? 'selecionada' : 'selecionadas'}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: colors.onPrimaryContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton(
                key: const Key('deck-selection-all'),
                onPressed: _busy || mainIds.isEmpty
                    ? null
                    : () => setState(() {
                        if (allSelected) {
                          _selectedRowIds.clear();
                        } else {
                          _selectedRowIds
                            ..clear()
                            ..addAll(mainIds);
                        }
                      }),
                child: Text(allSelected ? 'Limpar' : 'Todas'),
              ),
              IconButton(
                key: const Key('deck-selection-close'),
                tooltip: 'Sair da seleção',
                onPressed: _exitSelection,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.icon(
                key: const Key('deck-selection-owned'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _busy || validSelected.isEmpty
                    ? null
                    : () => _bulkSetOwned(deck, owned: true),
                icon: const Icon(Icons.check),
                label: const Text('Tenho'),
              ),
              OutlinedButton.icon(
                key: const Key('deck-selection-missing'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: _busy || validSelected.isEmpty
                    ? null
                    : () => _bulkSetOwned(deck, owned: false),
                icon: const Icon(Icons.remove_done_outlined),
                label: const Text('Falta'),
              ),
              OutlinedButton.icon(
                key: const Key('deck-selection-delete'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: colors.error,
                ),
                onPressed: _busy || removable.isEmpty
                    ? null
                    : () async {
                        await _removeRows(deck, removable);
                        if (mounted) _exitSelection();
                      },
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remover'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _showCardActions(
    LocalDeck deck,
    DeckCard row, {
    required bool reserve,
    ui.Image? image,
  }) async {
    if (_busy || _selecting) return;
    final isCommander = deck.commanderRowIds.contains(row.id);
    final canRemove = _canRemove(deck, row);
    final hasAllOwned = (row.owned ?? 0) == row.quantity;
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final colors = theme.colorScheme;
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(row.card.name, style: theme.textTheme.titleMedium),
                      if (row.card.editionName case final edition?)
                        Text(
                          edition,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (CardImageClipboard.supported || image != null)
                  ListTile(
                    key: const Key('card-action-copy-image'),
                    leading: const Icon(Icons.copy_outlined),
                    title: const Text('Copiar imagem'),
                    onTap: () => Navigator.pop(sheetContext, 'copy'),
                  ),
                ListTile(
                  key: const Key('card-action-select'),
                  leading: const Icon(Icons.checklist),
                  title: const Text('Selecionar cartas'),
                  onTap: () => Navigator.pop(sheetContext, 'select'),
                ),
                ListTile(
                  key: const Key('card-action-owned'),
                  leading: Icon(
                    hasAllOwned
                        ? Icons.remove_done_outlined
                        : Icons.inventory_2_outlined,
                  ),
                  title: Text(
                    hasAllOwned ? 'Desmarcar que tenho' : 'Marcar que tenho',
                  ),
                  onTap: () => Navigator.pop(sheetContext, 'owned'),
                ),
                ListTile(
                  key: const Key('card-action-art'),
                  leading: const Icon(Icons.image_outlined),
                  title: Text(
                    row.alternateArt == null
                        ? 'Outras artes'
                        : 'Arte escolhida',
                  ),
                  onTap: () => Navigator.pop(sheetContext, 'art'),
                ),
                if (!reserve && (isCommander || isDeckCommanderCandidate(row)))
                  ListTile(
                    key: const Key('card-action-commander'),
                    leading: const Icon(Icons.shield_outlined),
                    title: Text(
                      isCommander ? 'Tirar comandante' : 'Definir comandante',
                    ),
                    onTap: () => Navigator.pop(sheetContext, 'commander'),
                  ),
                ListTile(
                  key: const Key('card-action-details'),
                  leading: const Icon(Icons.info_outline),
                  title: const Text('Detalhes e preços'),
                  onTap: () => Navigator.pop(sheetContext, 'details'),
                ),
                ListTile(
                  key: const Key('card-action-delete'),
                  enabled: canRemove,
                  leading: Icon(
                    Icons.delete_outline,
                    color: canRemove ? colors.error : null,
                  ),
                  title: Text(
                    'Remover todas as cópias',
                    style: TextStyle(color: canRemove ? colors.error : null),
                  ),
                  onTap: () => Navigator.pop(sheetContext, 'delete'),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'copy':
        await copyCardImage(context, image);
        return;
      case 'select':
        setState(() {
          _selecting = true;
          _selectedRowIds.add(row.id);
        });
        return;
      case 'owned':
        await _editOwned(deck, row);
        return;
      case 'art':
        await _chooseArt(deck, row);
        return;
      case 'commander':
        await _setCommanderDesignation(deck, row);
        return;
      case 'details':
        await _cardDetails(deck, row, reserve: reserve);
        return;
      case 'delete':
        if (canRemove) await _removeRows(deck, {row.id});
        return;
    }
  }

  Widget _row(
    LocalDeck deck,
    DeckCard row,
    List<String>? roles, {
    bool reserve = false,
  }) {
    final available = _binderAvailable(row.card);
    final selected = _selecting && _selectedRowIds.contains(row.id);
    final meta = [
      if (row.card.editionName case final edition?) edition,
      if (row.card.typeLine case final type?) type,
    ].join(' · ');
    final colors = Theme.of(context).colorScheme;
    final secondary = colors.onSurfaceVariant;
    return Card(
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: colors.primary, width: 2),
            )
          : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _busy
            ? null
            : () {
                if (_selecting) {
                  _toggleSelection(row.id);
                } else {
                  _cardDetails(deck, row, reserve: reserve);
                }
              },
        onLongPress: _busy
            ? null
            : () => _showCardActions(deck, row, reserve: reserve),
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          row.card.name,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if (meta.isNotEmpty)
                          Text(
                            meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: secondary),
                          ),
                        if (available > 0)
                          Text(
                            'Na coleção: $available',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: secondary),
                          ),
                      ],
                    ),
                  ),
                  _rowMenu(deck, row, reserve: reserve),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Remover uma cópia de ${row.card.name}',
                        visualDensity: VisualDensity.compact,
                        onPressed:
                            _busy ||
                                (!_canRemove(deck, row) && row.quantity == 1)
                            ? null
                            : () => reserve
                                  ? _changeReserve(deck, row, -1)
                                  : _change(deck, row.card, -1),
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      Text('${row.quantity}'),
                      IconButton(
                        tooltip: 'Adicionar uma cópia de ${row.card.name}',
                        visualDensity: VisualDensity.compact,
                        onPressed: _busy
                            ? null
                            : () => reserve
                                  ? _changeReserve(deck, row, 1)
                                  : _change(deck, row.card, 1),
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
                  _roleDetails(
                    row.card,
                    roles,
                    manual: row.manualRoles != null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _roleDetails(
    MesaCardArt card,
    List<String>? roles, {
    bool manual = false,
  }) {
    if (!manual &&
        card.typeLine != null &&
        isLandCard({'type_line': card.typeLine})) {
      return const Text('Terreno');
    }
    if (roles == null) return const Text('Funções: sem dados');
    if (roles.isEmpty) {
      return Text(
        manual ? 'Funções manuais: nenhuma' : 'Funções: nenhuma identificada',
      );
    }
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        if (manual) const Chip(label: Text('Manual')),
        for (final role in roles)
          Chip(label: Text(deckAnalysisRoleLabel(role))),
      ],
    );
  }

  Widget _collectionFilterBar(LocalDeck deck) {
    final owned = deck.cards.fold<int>(0, (sum, row) => sum + (row.owned ?? 0));
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '$owned/${deck.count} neste deck · ${deck.count - owned} faltam',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        for (final filter in const ['Todos', 'Tenho', 'Faltam'])
          ChoiceChip(
            key: ValueKey('deck-collection-$filter'),
            visualDensity: VisualDensity.compact,
            label: Text(filter),
            selected: _collectionFilter == filter,
            onSelected: _busy
                ? null
                : (_) => setState(() => _collectionFilter = filter),
          ),
      ],
    );
  }

  Future<void> _reorderDecks(int oldIndex, int newIndex) async {
    if (_busy || _loadFailed || oldIndex == newIndex) return;
    final next = [..._decks];
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    await _commit(next);
  }

  Widget _commanderThumbnails(LocalDeck deck) {
    final commanders = deck.commanders;
    final width = commanders.length == 2 ? 30.0 : 38.0;
    final height = width * 88 / 63;
    if (commanders.isEmpty) {
      return Semantics(
        label: 'Sem comandante',
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        for (final commander in commanders)
          Semantics(
            image: true,
            label: 'Comandante: ${commander.card.name}',
            child: SizedBox(
              width: width,
              height: height,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: IgnorePointer(
                  child: _deckArtPreview(
                    commander.displayedArt,
                    widget.artPreviewBuilder,
                    thumbnail: true,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _libraryMenu() {
    PopupMenuItem<_LibraryMenuAction> item(
      _LibraryMenuAction value,
      IconData icon,
      String label, {
      required Key key,
      bool enabled = true,
    }) => PopupMenuItem<_LibraryMenuAction>(
      key: key,
      value: value,
      enabled: enabled,
      child: Row(
        children: [
          Icon(icon),
          const SizedBox(width: 12),
          Expanded(child: Text(label)),
        ],
      ),
    );

    return PopupMenuButton<_LibraryMenuAction>(
      key: const Key('deck-library-menu'),
      tooltip: 'Mais opções da biblioteca',
      enabled: !_busy && !_loadFailed,
      icon: const Icon(Icons.more_vert),
      onSelected: (action) async {
        if (_busy || _loadFailed) return;
        switch (action) {
          case _LibraryMenuAction.importDeck:
            await _import();
            return;
          case _LibraryMenuAction.restoreJson:
            await _restoreDecks();
            return;
          case _LibraryMenuAction.exportJson:
            if (_decks.isNotEmpty) await _exportDecks();
            return;
        }
      },
      itemBuilder: (_) => [
        item(
          _LibraryMenuAction.importDeck,
          Icons.content_paste,
          'Importar lista de deck',
          key: const Key('library-import-deck'),
        ),
        item(
          _LibraryMenuAction.restoreJson,
          Icons.restore,
          'Restaurar backup JSON',
          key: const Key('library-restore-json'),
        ),
        item(
          _LibraryMenuAction.exportJson,
          Icons.file_download,
          'Exportar backup JSON',
          key: const Key('library-export-json'),
          enabled: _decks.isNotEmpty,
        ),
      ],
    );
  }

  Widget _deckCardMenu(LocalDeck deck) {
    final errorColor = Theme.of(context).colorScheme.error;
    return PopupMenuButton<_DeckCardMenuAction>(
      key: ValueKey('deck-card-menu-${deck.id}'),
      tooltip: 'Mais opções de ${deck.name}',
      enabled: !_busy && !_loadFailed,
      icon: const Icon(Icons.more_vert),
      onSelected: (action) async {
        if (_busy || _loadFailed) return;
        switch (action) {
          case _DeckCardMenuAction.deleteDeck:
            await _deleteDeck(deck);
            return;
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem<_DeckCardMenuAction>(
          key: ValueKey('delete-deck-${deck.id}'),
          value: _DeckCardMenuAction.deleteDeck,
          child: Row(
            children: [
              Icon(Icons.delete_outline, color: errorColor),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Excluir deck',
                  style: TextStyle(color: errorColor),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _deckList() => ReorderableListView.builder(
    key: const PageStorageKey<String>('my-decks'),
    padding: const EdgeInsets.all(16),
    buildDefaultDragHandles: false,
    onReorderItem: _reorderDecks,
    header: Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Meus decks',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
              _libraryMenu(),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _busy ? null : _create,
                icon: const Icon(Icons.add),
                label: const Text('Novo deck'),
              ),
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => setState(() => _showBinder = true),
                icon: const Icon(Icons.inventory_2_outlined),
                label: const Text('Minha coleção'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            key: const Key('deck-catalog-actions'),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                OutlinedButton.icon(
                  key: const Key('decks-open-staples'),
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () =>
                              _catalogSection = CommanderCatalogSection.staples,
                        ),
                  icon: const Icon(Icons.auto_awesome_outlined),
                  label: const Text('Staples'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const Key('decks-open-game-changers'),
                  onPressed: _busy
                      ? null
                      : () => setState(
                          () => _catalogSection =
                              CommanderCatalogSection.gameChangers,
                        ),
                  icon: const Icon(Icons.gavel_outlined),
                  label: const Text('Game Changers e banidas'),
                ),
              ],
            ),
          ),
          if (_decks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text(
                'Crie seu primeiro deck. Ele fica salvo neste dispositivo.',
              ),
            ),
        ],
      ),
    ),
    itemCount: _decks.length,
    itemBuilder: (context, index) {
      final deck = _decks[index];
      return ReorderableDelayedDragStartListener(
        key: ValueKey('deck-card-${deck.id}'),
        index: index,
        enabled: !_busy && _decks.length > 1,
        child: Card(
          child: ListTile(
            contentPadding: const EdgeInsetsDirectional.only(start: 12, end: 4),
            horizontalTitleGap: 8,
            leading: _commanderThumbnails(deck),
            title: Text(deck.name),
            subtitle: Text(
              '${deck.count} ${deck.count == 1 ? 'carta' : 'cartas'}'
              '${deck.sideboardCount == 0 ? '' : ' · Reserva: ${deck.sideboardCount}'}',
            ),
            trailing: _deckCardMenu(deck),
            onTap: _busy ? null : () => setState(() => _selected = deck.id),
          ),
        ),
      );
    },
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
    if (_showBinder) return _binderPage();
    if (_catalogSection case final section?) {
      return CommanderCatalogView(
        initialSection: section,
        catalog: _catalog,
        preview: (art) =>
            _deckArtPreview(art, widget.artPreviewBuilder, thumbnail: true),
        onBack: () => setState(() => _catalogSection = null),
        onAddToDeck: useSearchedCard,
        openLiga: widget.open == null ? null : _openLigaCard,
      );
    }
    if (deck == null) return _deckList();
    final commanders = deck.commanders;
    final rolesByRow = {
      for (final row in deck.cards) row.id: row.functionalRoles,
    };
    final heading = <Widget>[
      Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _busy ? null : backToDeckList,
                icon: const Icon(Icons.arrow_back),
                label: const Text('Meus decks'),
              ),
            ),
          ),
          _deckMenu(deck),
        ],
      ),
      Text(deck.name, style: Theme.of(context).textTheme.headlineSmall),
      Text(
        '${deck.count} ${deck.count == 1 ? 'carta' : 'cartas'} · rascunho local',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      Text(
        'A legalidade do deck ainda não é verificada.',
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed: _busy ? null : () => _add(deck),
          icon: const Icon(Icons.search),
          label: const Text('Adicionar carta'),
        ),
      ),
      const SizedBox(height: 8),
      _deckQuickActions(deck),
      if (_busy) const LinearProgressIndicator(),
      if (_selecting) _selectionBar(deck),
      const SizedBox(height: 8),
      _viewSettings(),
      const SizedBox(height: 4),
      _collectionFilterBar(deck),
      if (deck.cards.isNotEmpty) _roleSummary(deck),
    ];
    if (_grid) return _gridView(deck, heading);
    return ListView(
      key: PageStorageKey<String>(
        'deck-${_stack ? 'stack' : 'list'}-${deck.id}',
      ),
      padding: const EdgeInsets.all(16),
      children: [
        ...heading,
        if (commanders.any(_visibleRow)) ...[
          const SizedBox(height: 12),
          Text(
            commanders.length == 1 ? 'Comandante' : 'Comandantes',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          for (final row in commanders.where(_visibleRow))
            _row(deck, row, rolesByRow[row.id]),
        ],
        for (final category in FavoriteCardType.values)
          if (deck.cards.any(
            (row) =>
                !deck.commanderRowIds.contains(row.id) &&
                _visibleRow(row) &&
                FavoriteCardType.of(row.card) == category,
          ))
            _category(deck, category, rolesByRow),
        if (deck.sideboard.any(_visibleRow))
          _listSection(deck, 'reserve', 'Reserva (${deck.sideboardCount})', [
            if (_stack)
              _stackGroup(
                deck,
                _sortedRows(deck.sideboard.where(_visibleRow).toList()),
                reserve: true,
              )
            else
              for (final row in _sortedRows(
                deck.sideboard.where(_visibleRow).toList(),
              ))
                _row(deck, row, row.functionalRoles, reserve: true),
          ]),
        _consideringSection(deck),
        _tokensSection(deck),
        if (deck.cards.isEmpty)
          const Text('Adicione cartas do catálogo para montar seu deck.'),
      ],
    );
  }

  Widget _deckMenu(LocalDeck deck) {
    final hasRemovable =
        deck.cards.any((row) => _canRemove(deck, row)) ||
        deck.sideboard.isNotEmpty;
    PopupMenuItem<_DeckMenuAction> item(
      _DeckMenuAction value,
      IconData icon,
      String label, {
      Key? key,
      bool enabled = true,
      bool destructive = false,
    }) {
      final color = destructive && enabled
          ? Theme.of(context).colorScheme.error
          : null;
      return PopupMenuItem<_DeckMenuAction>(
        key: key,
        value: value,
        enabled: enabled,
        child: Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label, style: TextStyle(color: color)),
            ),
          ],
        ),
      );
    }

    return PopupMenuButton<_DeckMenuAction>(
      key: const Key('deck-actions-menu'),
      tooltip: 'Mais opções do deck',
      enabled: !_busy && !_loadFailed,
      icon: const Icon(Icons.more_vert),
      onSelected: (action) async {
        if (!_isCurrent(deck)) return;
        switch (action) {
          case _DeckMenuAction.importDeck:
            await _import();
            return;
          case _DeckMenuAction.exportTxt:
            await _exportDecks(txt: deck);
            return;
          case _DeckMenuAction.exportJson:
            await _exportDecks();
            return;
          case _DeckMenuAction.importJson:
            await _restoreDecks();
            return;
          case _DeckMenuAction.undoCards:
            if (_canUndoCards(deck)) await _undoCardsEdit(_lastCardUndo!);
            return;
          case _DeckMenuAction.removeRows:
            await _chooseRowsToRemove(deck);
            return;
          case _DeckMenuAction.renameDeck:
            await _rename(deck);
            return;
          case _DeckMenuAction.deleteDeck:
            await _deleteDeck(deck);
            return;
        }
      },
      itemBuilder: (_) => [
        item(
          _DeckMenuAction.importDeck,
          Icons.content_paste,
          'Importar novo deck',
        ),
        item(
          _DeckMenuAction.exportTxt,
          Icons.file_download,
          'Exportar lista TXT',
        ),
        item(
          _DeckMenuAction.exportJson,
          Icons.save_outlined,
          'Exportar backup JSON',
        ),
        item(
          _DeckMenuAction.importJson,
          Icons.restore,
          'Restaurar backup JSON',
        ),
        if (_canUndoCards(deck))
          item(
            _DeckMenuAction.undoCards,
            Icons.undo,
            'Desfazer última inclusão/troca',
            key: const Key('deck-undo-cards'),
          ),
        item(
          _DeckMenuAction.removeRows,
          Icons.delete_outline,
          'Remover cartas',
          key: const Key('deck-remove-selection'),
          enabled: hasRemovable,
          destructive: true,
        ),
        item(_DeckMenuAction.renameDeck, Icons.edit_outlined, 'Renomear deck'),
        item(
          _DeckMenuAction.deleteDeck,
          Icons.delete_outline,
          'Excluir deck',
          key: const Key('deck-delete-open'),
          destructive: true,
        ),
      ],
    );
  }

  Widget _deckQuickActions(LocalDeck deck) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 8.0;
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final sideBySide = constraints.maxWidth >= 264 * scale + gap;
      final width = sideBySide
          ? (constraints.maxWidth - gap) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          SizedBox(
            width: width,
            child: Tooltip(
              message: 'Análise do deck',
              child: OutlinedButton.icon(
                key: const Key('deck-analysis-open'),
                onPressed: _busy ? null : () => _showAnalysis(deck),
                icon: const Icon(Icons.bar_chart),
                label: const Text('Análise'),
              ),
            ),
          ),
          SizedBox(
            width: width,
            child: Tooltip(
              message: 'Melhorias do deck',
              child: OutlinedButton.icon(
                key: const Key('deck-improvements-open'),
                onPressed: _busy ? null : () => _improvements(deck),
                icon: const Icon(Icons.auto_awesome),
                label: const Text('Melhorias'),
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _viewSettings() {
    final enabled = _densityLoaded && !_savingDensity;
    return Semantics(
      container: true,
      label: 'Visualização do deck',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: const Text('Lista por nome'),
                selected: !_grid && !_stack,
                onSelected: enabled ? (_) => _setDensity(grid: false) : null,
              ),
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: const Text('Grade de cartas'),
                selected: _grid,
                onSelected: enabled ? (_) => _setDensity(grid: true) : null,
              ),
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: const Text('Pilha de cartas'),
                selected: _stack,
                onSelected: enabled ? (_) => _setDensity(stack: true) : null,
              ),
            ],
          ),
          if (_grid)
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                DropdownButton<int>(
                  key: const Key('deck-grid-rows'),
                  value: _rows,
                  onChanged: enabled
                      ? (value) => _setDensity(rows: value)
                      : null,
                  items: [
                    for (var value = 2; value <= 6; value++)
                      DropdownMenuItem(
                        value: value,
                        child: Text('$value linhas'),
                      ),
                  ],
                ),
                DropdownButton<int>(
                  key: const Key('deck-grid-columns'),
                  value: _columns,
                  onChanged: enabled
                      ? (value) => _setDensity(columns: value)
                      : null,
                  items: [
                    for (var value = 1; value <= 5; value++)
                      DropdownMenuItem(
                        value: value,
                        child: Text('$value colunas'),
                      ),
                  ],
                ),
              ],
            ),
        ],
      ),
    );
  }

  List<DeckCard> _sortedRows(Iterable<DeckCard> rows) => rows.toList()
    ..sort((a, b) {
      final name = a.card.name.toLowerCase().compareTo(
        b.card.name.toLowerCase(),
      );
      return name == 0 ? a.id.compareTo(b.id) : name;
    });

  Widget _gridView(LocalDeck deck, List<Widget> heading) => LayoutBuilder(
    builder: (context, viewport) {
      const gap = 8.0;
      final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
      final width = (viewport.maxWidth - 32).clamp(1.0, double.infinity);
      final columns = ((width + gap) / (72 * scale + gap))
          .floor()
          .clamp(1, _columns)
          .toInt();
      // Keep the requested density, but never make a tile taller than
      // the selected column width needs for an uncropped portrait card.
      // The remaining space is available to more rows rather than a dark
      // background above and below the art.
      final tileWidth = (width - gap * (columns - 1)) / columns;
      final caption = TextPainter(
        text: TextSpan(
          text: 'Ág ×1',
          style: Theme.of(context).textTheme.labelSmall,
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final captionHeight = 2 * caption.height + 12;
      caption.dispose();
      final minHeight = 56 + captionHeight;
      final rows = ((viewport.maxHeight + gap) / (minHeight + gap))
          .floor()
          .clamp(1, _rows)
          .toInt();
      final preferredExtent = ((viewport.maxHeight - gap * (rows - 1)) / rows)
          .clamp(minHeight, double.infinity)
          .toDouble();
      final naturalExtent = (tileWidth - 8) * 88 / 63 + captionHeight;
      final extent = preferredExtent < naturalExtent
          ? preferredExtent
          : naturalExtent;
      final visibleRows = ((viewport.maxHeight + gap) / (extent + gap))
          .floor()
          .clamp(1, 999);
      final delegate = SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisExtent: extent,
        mainAxisSpacing: gap,
        crossAxisSpacing: gap,
      );

      List<Widget> group(
        String name,
        String id,
        List<DeckCard> entries, {
        bool reserve = false,
        bool commander = false,
      }) {
        final key = '${deck.id}:$id';
        final expanded = commander || !_collapsedSections.contains(key);
        final sorted = _sortedRows(entries);
        return [
          SliverToBoxAdapter(
            child: commander
                ? Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 8),
                    child: Text(
                      name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  )
                : ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(name),
                    trailing: Icon(
                      expanded ? Icons.expand_less : Icons.expand_more,
                    ),
                    onTap: () => setState(() {
                      if (expanded) {
                        _collapsedSections.add(key);
                      } else {
                        _collapsedSections.remove(key);
                      }
                    }),
                  ),
          ),
          if (expanded)
            SliverGrid(
              key: ValueKey('deck-grid-section-$key'),
              gridDelegate: delegate,
              delegate: SliverChildBuilderDelegate(
                (_, index) => _gridCard(
                  deck,
                  sorted[index],
                  reserve: reserve,
                  commander: commander,
                ),
                childCount: sorted.length,
              ),
            ),
        ];
      }

      List<Widget> categoryGroup(FavoriteCardType category) {
        final entries = deck.cards
            .where(
              (row) =>
                  !deck.commanderRowIds.contains(row.id) &&
                  _visibleRow(row) &&
                  FavoriteCardType.of(row.card) == category,
            )
            .toList();
        if (entries.isEmpty) return [];
        final count = entries.fold<int>(0, (sum, row) => sum + row.quantity);
        return group('${category.label} ($count)', category.name, entries);
      }

      final commanders = deck.commanders;
      return CustomScrollView(
        key: PageStorageKey<String>('deck-grid-${deck.id}'),
        scrollCacheExtent: const rendering.ScrollCacheExtent.pixels(0),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...heading,
                  if (visibleRows != _rows || columns != _columns)
                    Text('Nesta tela: $visibleRows linhas × $columns colunas'),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            sliver: SliverMainAxisGroup(
              slivers: [
                if (commanders.any(_visibleRow))
                  ...group(
                    commanders.length == 1 ? 'Comandante' : 'Comandantes',
                    'commander',
                    commanders.where(_visibleRow).toList(),
                    commander: true,
                  ),
                for (final category in FavoriteCardType.values)
                  ...categoryGroup(category),
                if (deck.sideboard.any(_visibleRow))
                  ...group(
                    'Reserva (${deck.sideboardCount})',
                    'reserve',
                    deck.sideboard.where(_visibleRow).toList(),
                    reserve: true,
                  ),
                SliverToBoxAdapter(child: _consideringSection(deck)),
                SliverToBoxAdapter(child: _tokensSection(deck)),
                if (deck.cards.isEmpty)
                  const SliverToBoxAdapter(
                    child: Text(
                      'Adicione cartas do catálogo para montar seu deck.',
                    ),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );

  Widget _gridCard(
    LocalDeck deck,
    DeckCard row, {
    required bool reserve,
    required bool commander,
  }) {
    final owned = row.owned ?? 0;
    final ownership = owned == 0 ? '' : ', tenho $owned de ${row.quantity}';
    final selected = _selecting && _selectedRowIds.contains(row.id);
    final action = _busy
        ? null
        : () {
            if (_selecting) {
              _toggleSelection(row.id);
            } else {
              _cardDetails(deck, row, reserve: reserve);
            }
          };
    final longPress = _busy
        ? null
        : () => _showCardActions(deck, row, reserve: reserve);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final textStyle = theme.textTheme.labelSmall;
    return Semantics(
      key: ValueKey('deck-grid-card-${row.id}'),
      label: '${row.card.name}, ${row.quantity} cópias$ownership',
      selected: selected,
      button: true,
      enabled: action != null,
      onTap: action,
      excludeSemantics: true,
      child: Card(
        margin: EdgeInsets.zero,
        color: commander ? colors.secondaryContainer : null,
        shape: selected
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colors.primary, width: 2.5),
              )
            : null,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          excludeFromSemantics: true,
          onTap: action,
          onLongPress: longPress,
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.all(4),
                child: Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: 63 / 88,
                          child: LayoutBuilder(
                            builder: (context, bounds) => ClipRRect(
                              // Match the card's rounded corners at its actual
                              // size and trim faint outer white corner pixels.
                              borderRadius: BorderRadius.circular(
                                bounds.maxWidth * .048,
                              ),
                              child: Transform.scale(
                                scale: 1.025,
                                child: CardLongPressInterceptor(
                                  onLongPress: (_, image) => _showCardActions(
                                    deck,
                                    row,
                                    reserve: reserve,
                                    image: image,
                                  ),
                                  child: _deckArtPreview(
                                    row.displayedArt,
                                    widget.artPreviewBuilder,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Text(
                      row.card.name,
                      style: textStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text('×${row.quantity}', style: textStyle, maxLines: 1),
                    if (_binderAvailable(row.card) > 0)
                      Text(
                        'Na coleção: ${_binderAvailable(row.card)}',
                        style: textStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              if (owned > 0)
                Positioned(
                  top: 4,
                  left: 4,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      key: ValueKey('deck-grid-owned-${row.id}'),
                      decoration: BoxDecoration(
                        color: const Color(0xFF18663B),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(3),
                        child: Icon(
                          owned >= row.quantity ? Icons.check : Icons.pie_chart,
                          color: Colors.white,
                          size: 14,
                        ),
                      ),
                    ),
                  ),
                ),
              if (selected)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Icon(
                    Icons.check_circle,
                    color: colors.primary,
                    size: 20,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _roleSummary(LocalDeck deck) {
    final summary = analyzeDeck(deck).active;
    final unknown = summary.unknownRoles;
    final roles = cardDisplayRoleKeys.where(
      (role) => summary.roleCount(role) > 0,
    );
    final expanded = _expandedRoleSections.contains(deck.id);
    return _drawer(
      key: ValueKey('deck-functional-roles-${deck.id}'),
      expanded: expanded,
      toggle: () => setState(() {
        if (expanded) {
          _expandedRoleSections.remove(deck.id);
        } else {
          _expandedRoleSections.add(deck.id);
        }
      }),
      title: 'Funções estimadas',
      subtitle: '$unknown ${unknown == 1 ? 'carta' : 'cartas'} sem dados',
      children: [
        const Text(
          'Classificação local aproximada ou ajustada manualmente. Uma carta pode ter várias funções.',
        ),
        if (roles.isEmpty) const Text('Nenhuma função identificada.'),
        for (final role in roles)
          ListTile(
            dense: true,
            title: Text(deckAnalysisRoleLabel(role)),
            trailing: Text('${summary.roleCount(role)}'),
            onTap: _busy ? null : () => _showRoleCards(deck, role),
          ),
      ],
    );
  }

  Future<void> _showRoleCards(LocalDeck deck, String role) async {
    final entry = await showDeckAnalysisRoleCards(
      context,
      role,
      analyzeDeck(deck).active,
    );
    if (!mounted || entry == null) return;
    await _openAnalysisCard(deck, entry);
  }

  Future<LocalDeck?> _completeAnalysis(LocalDeck deck) async {
    if (!_isCurrent(deck)) return null;
    try {
      final confirmed = await _importCatalog.completeAnalysis(
        deck,
        stillCurrent: () => _isCurrent(deck),
      );
      if (!_isCurrent(deck)) return null;
      final next = deck.withAnalysisMetadata(confirmed);
      if (identical(next, deck)) return null;
      await _replace(next);
      return _isCurrent(next) ? _deck : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _showAnalysis(LocalDeck deck) => showDeckAnalysis(
    context,
    deck,
    complete: _completeAnalysis,
    openCard: (entry) async {
      final live = _deck;
      if (live != null && live.id == deck.id) {
        await _openAnalysisCard(live, entry);
      }
    },
  );

  Future<void> _openAnalysisCard(
    LocalDeck deck,
    DeckAnalysisEntry entry,
  ) async {
    final live = _deck;
    if (!mounted ||
        live == null ||
        live.id != deck.id ||
        live.revision != deck.revision ||
        _busy ||
        _loadFailed) {
      return;
    }
    final reserve = entry.area == DeckAnalysisArea.reserve;
    final rows = reserve ? live.sideboard : live.cards;
    for (final row in rows) {
      if (row.id == entry.row.id) {
        await _cardDetails(live, row, reserve: reserve);
        return;
      }
    }
  }

  Widget _listSection(
    LocalDeck deck,
    String id,
    String title,
    List<Widget> children,
  ) {
    final key = '${deck.id}:$id';
    final expanded = !_collapsedSections.contains(key);
    return _drawer(
      key: ValueKey('deck-list-section-$key'),
      expanded: expanded,
      toggle: () => setState(() {
        if (expanded) {
          _collapsedSections.add(key);
        } else {
          _collapsedSections.remove(key);
        }
      }),
      title: title,
      children: children,
    );
  }

  // State belongs to the deck/section, not a lazily recycled ExpansionTile.
  // Using one controlled source also prevents list and grid from disagreeing.
  Widget _drawer({
    required Key key,
    required bool expanded,
    required VoidCallback toggle,
    required String title,
    String? subtitle,
    required List<Widget> children,
  }) => Column(
    key: key,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ListTile(
        title: Text(title),
        subtitle: subtitle == null ? null : Text(subtitle),
        trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
        onTap: toggle,
      ),
      AnimatedSize(
        duration: MediaQuery.of(context).disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 180),
        alignment: Alignment.topCenter,
        child: expanded
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              )
            : const SizedBox.shrink(),
      ),
    ],
  );

  Widget _stackGroup(
    LocalDeck deck,
    List<DeckCard> rows, {
    bool reserve = false,
  }) => Align(
    alignment: Alignment.centerLeft,
    child: SizedBox(
      width: 300,
      child: DeckCardStack(
        rows: rows,
        enabled: !_busy,
        binderAvailable: (row) => _binderAvailable(row.card),
        preview: (row) =>
            _deckArtPreview(row.displayedArt, widget.artPreviewBuilder),
        onOpen: (row) => _cardDetails(deck, row, reserve: reserve),
      ),
    ),
  );

  Widget _category(
    LocalDeck deck,
    FavoriteCardType category,
    Map<String, List<String>?> rolesByRow,
  ) {
    final rows = deck.cards
        .where(
          (row) =>
              !deck.commanderRowIds.contains(row.id) &&
              _visibleRow(row) &&
              FavoriteCardType.of(row.card) == category,
        )
        .toList();
    final count = rows.fold<int>(0, (total, row) => total + row.quantity);
    return _listSection(deck, category.name, '${category.label} ($count)', [
      if (_stack)
        _stackGroup(deck, _sortedRows(rows))
      else
        for (final row in _sortedRows(rows))
          _row(deck, row, rolesByRow[row.id]),
    ]);
  }
}

Widget _deckArtPreview(
  MesaCardArt art,
  Widget Function(MesaCardArt)? builder, {
  bool thumbnail = false,
}) =>
    builder?.call(art) ??
    ResilientCardImage(
      url:
          ((thumbnail ? art.cardThumbnail : null) ??
                  art.cardPreview ??
                  art.image)
              .toString(),
      fit: BoxFit.contain,
      gaplessPlayback: true,
      cacheWidth: thumbnail ? 144 : 360,
      excludeFromSemantics: true,
      frameBuilder: thumbnail ? null : cardClipboardFrameBuilder,
      errorBuilder: (_, _, _) => const CardCopyFrame(
        image: null,
        child: Icon(Icons.broken_image_outlined),
      ),
    );

class _DeckRemoveSelection extends StatefulWidget {
  const _DeckRemoveSelection({
    required this.deck,
    required this.rows,
    required this.reserve,
  });

  final LocalDeck deck;
  final List<DeckCard> rows;
  final List<DeckCard> reserve;

  @override
  State<_DeckRemoveSelection> createState() => _DeckRemoveSelectionState();
}

class _DeckRemoveSelectionState extends State<_DeckRemoveSelection> {
  final _selected = <String>{};
  bool _oneCopy = false;

  @override
  Widget build(BuildContext context) {
    final entries = [
      for (final row in widget.rows) (row, false),
      for (final row in widget.reserve) (row, true),
    ];
    return AlertDialog(
      title: const Text('Selecionar cartas'),
      content: SizedBox(
        width: 360,
        height: (MediaQuery.sizeOf(context).height * .42)
            .clamp(120.0, 360.0)
            .toDouble(),
        child: Column(
          children: [
            CheckboxListTile(
              dense: true,
              key: const Key('deck-remove-one-copy'),
              title: const Text('Uma cópia de cada'),
              subtitle: const Text('Desmarcado: remover todas as cópias.'),
              value: _oneCopy,
              onChanged: (value) => setState(() => _oneCopy = value == true),
            ),
            Expanded(
              child: Material(
                type: MaterialType.transparency,
                clipBehavior: Clip.hardEdge,
                child: ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (_, index) {
                    final (row, reserve) = entries[index];
                    final commander = widget.deck.commanderRowIds.contains(
                      row.id,
                    );
                    return CheckboxListTile(
                      key: ValueKey('deck-remove-row-${row.id}'),
                      title: Text(row.card.name),
                      subtitle: Text(
                        '${commander
                            ? 'Comandante protegido'
                            : reserve
                            ? 'Reserva'
                            : 'Deck'} · ×${row.quantity}',
                      ),
                      value: _selected.contains(row.id),
                      onChanged: commander
                          ? null
                          : (checked) => setState(() {
                              if (checked == true) {
                                _selected.add(row.id);
                              } else {
                                _selected.remove(row.id);
                              }
                            }),
                    );
                  },
                ),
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
        FilledButton(
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.pop(context, (
                  rowIds: Set<String>.of(_selected),
                  oneCopy: _oneCopy,
                )),
          child: Text('Revisar remoção (${_selected.length})'),
        ),
      ],
    );
  }
}

/// Compare printings of a known catalog card without storing an art preference
/// or changing the original printing, price, ownership or deck.
Future<void> showStandaloneCardArt(
  BuildContext context, {
  required MesaCardArt card,
  required MesaArtSearch catalog,
  Widget Function(MesaCardArt)? previewBuilder,
  ImageProvider<Object> Function(MesaCardArt)? imageProvider,
  Future<void> Function()? openLiga,
}) => showDialog<void>(
  context: context,
  builder: (_) => _DeckArtDialog(
    row: DeckCard('preview', card, 1),
    catalog: catalog,
    previewBuilder: previewBuilder,
    imageProvider: imageProvider,
    openLiga: openLiga,
    previewOnly: true,
  ),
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
    this.openLiga,
    this.previewOnly = false,
  });
  final DeckCard row;
  final MesaArtSearch catalog;
  final Widget Function(MesaCardArt)? previewBuilder;
  final ImageProvider<Object> Function(MesaCardArt)? imageProvider;
  final Future<void> Function()? openLiga;
  final bool previewOnly;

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
      (_index == _target && _outgoing == null && _frames[_index]?.info != null);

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

  void _move(int delta) => _selectArt(_target + delta);

  void _selectArt(int next) {
    if (next < 0 || next >= _arts.length || next == _target) return;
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
      return CardCopyFrame(
        image: null,
        child: Center(
          child: Icon(
            _frames[_index]?.failed == true
                ? Icons.broken_image_outlined
                : Icons.image_outlined,
          ),
        ),
      );
    }
    final current = _rawFrame(info, 'deck-art-decoded-frame');
    final outgoing = _outgoing;
    if (outgoing == null) {
      // The displayed frame is copyable only when the selection is settled.
      // A pending target or a moving pair cannot be mistaken for it.
      if (_index != _target) return current;
      return CardCopyFrame(
        key: const Key('deck-art-copy-frame'),
        image: info.image,
        child: current,
      );
    }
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
    _gridScroll.dispose();
    _editionScroll.dispose();
    super.dispose();
  }

  final _gridScroll = ScrollController();
  final _editionScroll = ScrollController();
  bool _byEdition = false;
  int _page = 1;
  bool _hasMore = false;
  bool _loadingMore = false;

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

  Future<void> _load({bool more = false}) async {
    if (more && (_loading || _loadingMore || !_hasMore)) return;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
      }
    });
    final nextPage = more ? _page + 1 : 1;
    try {
      final result = await widget.catalog.printingsPage(
        widget.row.card,
        page: nextPage,
      );
      if (!mounted) return;
      setState(() {
        final seen = _arts.map((art) => art.image.path).toSet();
        _arts.addAll(
          result.cards.where(
            (art) =>
                DeckCard.canUseAlternate(widget.row.card, art) &&
                seen.add(art.image.path),
          ),
        );
        _page = nextPage;
        _hasMore = result.hasMore;
        _status = _arts.length == 1
            ? 'Nenhuma outra arte confirmada nesta consulta.'
            : null;
      });
      _warmWindow();
    } on MesaArtSearchProblem catch (error) {
      if (mounted) setState(() => _status = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _status = 'Não foi possível consultar as artes.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  Widget _thumbnail(MesaCardArt art) {
    // Thumbnails are independent, small, lazy previews. Never retain all
    // full-size frames or replace the currently decoded carousel image.
    if (widget.previewBuilder case final preview?) return preview(art);
    return ResilientCardImage(
      url: (art.cardPreview ?? art.image).toString(),
      cacheWidth: 96,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined),
    );
  }

  Widget _artGrid() {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final many = _arts.length > 3;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (many)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  key: const Key('deck-art-view-grid'),
                  visualDensity: VisualDensity.compact,
                  label: Text('Miniaturas (${_arts.length})'),
                  selected: !_byEdition,
                  onSelected: (_) => setState(() => _byEdition = false),
                ),
                ChoiceChip(
                  key: const Key('deck-art-view-editions'),
                  visualDensity: VisualDensity.compact,
                  label: const Text('Por edição'),
                  selected: _byEdition,
                  onSelected: (_) => setState(() => _byEdition = true),
                ),
              ],
            ),
          ),
        SizedBox(
          height: many ? 236 : 136,
          child: Material(
            type: MaterialType.transparency,
            clipBehavior: Clip.hardEdge,
            child: _byEdition && many
                ? Scrollbar(
                    controller: _editionScroll,
                    thumbVisibility: true,
                    child: ListView.builder(
                      key: const Key('deck-art-editions'),
                      controller: _editionScroll,
                      primary: false,
                      padding: const EdgeInsets.only(right: 10),
                      itemCount: _arts.length,
                      itemBuilder: (context, index) {
                        final art = _arts[index];
                        final selected = index == _target;
                        final title = index == 0
                            ? 'Arte original'
                            : art.editionName ?? 'Outra impressão';
                        return ListTile(
                          key: ValueKey('deck-art-edition-$index'),
                          dense: true,
                          selected: selected,
                          selectedTileColor: colors.primaryContainer.withValues(
                            alpha: .45,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          title: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: art.artist.isEmpty
                              ? null
                              : Text(
                                  art.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          trailing: selected
                              ? Icon(Icons.check, color: colors.primary)
                              : null,
                          onTap: () => _selectArt(index),
                        );
                      },
                    ),
                  )
                : Scrollbar(
                    controller: _gridScroll,
                    thumbVisibility: many,
                    child: GridView.builder(
                      key: const Key('deck-art-thumbnails'),
                      controller: _gridScroll,
                      primary: false,
                      padding: EdgeInsets.only(right: many ? 10 : 0),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 108,
                            mainAxisSpacing: 6,
                            crossAxisSpacing: 6,
                            childAspectRatio: .72,
                          ),
                      itemCount: _arts.length,
                      itemBuilder: (context, index) {
                        final art = _arts[index];
                        final selected = index == _target;
                        final label = 'Selecionar arte ${index + 1}';
                        return Semantics(
                          button: true,
                          selected: selected,
                          label: label,
                          child: Tooltip(
                            message: label,
                            child: InkWell(
                              key: ValueKey('deck-art-thumbnail-$index'),
                              borderRadius: BorderRadius.circular(8),
                              onTap: () => _selectArt(index),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: selected
                                        ? colors.primary
                                        : colors.outlineVariant,
                                    width: selected ? 2 : 1,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(3),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(5),
                                    child: _thumbnail(art),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  Widget? _artMenu() {
    if (widget.previewOnly && widget.openLiga == null) return null;
    return PopupMenuButton<String>(
      key: const Key('deck-art-actions-menu'),
      tooltip: 'Mais opções da arte',
      icon: const Icon(Icons.more_vert),
      onSelected: (value) {
        if (value == 'original' && widget.row.alternateArt != null) {
          Navigator.pop(context, const _DeckArtChoice(null));
        } else if (value == 'liga') {
          widget.openLiga?.call();
        }
      },
      itemBuilder: (_) => [
        if (!widget.previewOnly)
          PopupMenuItem<String>(
            key: const Key('deck-art-restore-original'),
            value: 'original',
            enabled: widget.row.alternateArt != null,
            child: const Row(
              children: [
                Icon(Icons.restore),
                SizedBox(width: 12),
                Expanded(child: Text('Voltar arte original')),
              ],
            ),
          ),
        if (widget.openLiga != null)
          const PopupMenuItem<String>(
            key: Key('deck-art-open-liga'),
            value: 'liga',
            child: Row(
              children: [
                Icon(Icons.open_in_new),
                SizedBox(width: 12),
                Expanded(child: Text('Ver na LigaMagic')),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _compareArt() async {
    if (!_canUse) return;
    final candidate = _arts[_index];
    final current = widget.row.displayedArt;
    if (current.image == candidate.image) return;
    final info = _frames[_index]?.info;
    final choice = await showDialog<_DeckArtChoice>(
      context: context,
      builder: (dialogContext) {
        Widget column(String label, MesaCardArt art, Widget preview) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, textAlign: TextAlign.center),
            SizedBox(height: 156, child: Center(child: preview)),
            Text(art.editionName ?? art.artist, textAlign: TextAlign.center),
          ],
        );
        final panels = [
          column(
            widget.previewOnly ? 'Arte original' : 'Arte em uso',
            current,
            _deckArtPreview(current, widget.previewBuilder),
          ),
          column(
            'Arte candidata',
            candidate,
            info == null
                ? _deckArtPreview(candidate, widget.previewBuilder)
                : RawImage(
                    image: info.image,
                    scale: info.scale,
                    fit: BoxFit.contain,
                  ),
          ),
        ];
        // AlertDialog asks its contents for intrinsic dimensions. Choose
        // the layout from the viewport, without an intrinsic LayoutBuilder.
        final stacked = MediaQuery.sizeOf(dialogContext).width < 348;
        final hasMenu = !widget.previewOnly || widget.openLiga != null;
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 20,
          ),
          titlePadding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
          contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          title: Row(
            children: [
              const Expanded(child: Text('Comparar artes')),
              if (hasMenu)
                PopupMenuButton<String>(
                  key: const Key('deck-art-compare-menu'),
                  tooltip: 'Mais opções da comparação',
                  icon: const Icon(Icons.more_vert),
                  onSelected: (value) {
                    if (value == 'original' &&
                        widget.row.alternateArt != null) {
                      Navigator.pop(dialogContext, const _DeckArtChoice(null));
                    } else if (value == 'liga') {
                      widget.openLiga?.call();
                    }
                  },
                  itemBuilder: (_) => [
                    if (!widget.previewOnly)
                      PopupMenuItem<String>(
                        key: const Key('deck-art-compare-restore'),
                        value: 'original',
                        enabled: widget.row.alternateArt != null,
                        child: const Row(
                          children: [
                            Icon(Icons.restore),
                            SizedBox(width: 12),
                            Expanded(child: Text('Voltar arte original')),
                          ],
                        ),
                      ),
                    if (widget.openLiga != null)
                      const PopupMenuItem<String>(
                        key: Key('deck-art-compare-liga'),
                        value: 'liga',
                        child: Row(
                          children: [
                            Icon(Icons.open_in_new),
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
          content: SizedBox(
            width: 380,
            child: stacked
                ? Column(
                    key: const Key('deck-art-comparison-pair'),
                    mainAxisSize: MainAxisSize.min,
                    children: panels,
                  )
                : Row(
                    key: const Key('deck-art-comparison-pair'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: panels[0]),
                      const SizedBox(width: 8),
                      Expanded(child: panels[1]),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Voltar'),
            ),
            if (!widget.previewOnly)
              FilledButton(
                onPressed: () => Navigator.pop(
                  dialogContext,
                  _DeckArtChoice(_index == 0 ? null : candidate),
                ),
                child: const Text('Usar arte'),
              ),
          ],
        );
      },
    );
    if (mounted && choice != null) Navigator.pop(context, choice);
  }

  @override
  Widget build(BuildContext context) {
    final art = _arts[_index];
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final caption = [
      _index == 0 ? 'Arte original' : art.editionName ?? 'Outra impressão',
      if (art.artist.isNotEmpty) art.artist,
    ].join(' · ');
    final menu = _artMenu();
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      titlePadding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      title: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Outras artes'),
                Text(
                  'Arte ${_index + 1} de ${_arts.length}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (menu != null) menu,
        ],
      ),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: 'Arte anterior',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 48,
                    ),
                    onPressed: _target == 0 ? null : () => _move(-1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(child: SizedBox(height: 224, child: _preview(art))),
                  IconButton(
                    tooltip: 'Próxima arte',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 40,
                      minHeight: 48,
                    ),
                    onPressed: _target + 1 == _arts.length
                        ? null
                        : () => _move(1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                caption,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
              if (_index != _target)
                const Text(
                  'Preparando próxima arte…',
                  textAlign: TextAlign.center,
                ),
              if (_imageError case final error?)
                Text(error, textAlign: TextAlign.center),
              if (_loading) const LinearProgressIndicator(),
              if (_arts.length > 1) ...[
                const SizedBox(height: 8),
                Center(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed:
                        _canUse && art.image != widget.row.displayedArt.image
                        ? _compareArt
                        : null,
                    icon: const Icon(Icons.compare_outlined),
                    label: Text(
                      widget.previewOnly
                          ? 'Comparar com a arte original'
                          : 'Comparar com a arte em uso',
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                _artGrid(),
                if (_hasMore) ...[
                  const SizedBox(height: 6),
                  Center(
                    child: OutlinedButton.icon(
                      key: const Key('deck-art-load-more'),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: _loading || _loadingMore
                          ? null
                          : () => _load(more: true),
                      icon: const Icon(Icons.expand_more),
                      label: Text(
                        _loadingMore ? 'Carregando…' : 'Ver mais edições',
                      ),
                    ),
                  ),
                ],
              ],
              if (_status case final status?) ...[
                const SizedBox(height: 6),
                Text(
                  status,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              if (widget.previewOnly) ...[
                const SizedBox(height: 4),
                Text(
                  'Visualização temporária. Nenhuma carta nem preço é alterado.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 10,
                    height: 1.25,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 4),
              Text(
                mesaArtNotice,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10,
                  height: 1.25,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(widget.previewOnly ? 'Fechar' : 'Cancelar'),
        ),
        if (!widget.previewOnly)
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
  const _DeckCardSearch({
    required this.catalog,
    this.openLiga,
    this.multiple = false,
    this.confirmOnSelect = false,
    this.initialQuery = '',
    this.preview,
    this.captureCard,
  });
  final MesaArtSearch catalog;
  final String initialQuery;
  final Widget Function(MesaCardArt)? preview;
  final Future<void> Function(MesaCardArt)? openLiga;
  final bool multiple;
  final bool confirmOnSelect;
  final Future<List<String>?> Function()? captureCard;
  @override
  State<_DeckCardSearch> createState() => _DeckCardSearchState();
}

class _DeckCardSearchState extends State<_DeckCardSearch> {
  Future<void> _pickArtFor(int index, MesaCardArt card) async {
    if (_busy || index < 0 || index >= _cards.length) return;
    if (card.oracleId == null) {
      showMiaugicNotice(
        context,
        'Carta antiga sem identidade confirmada para buscar outras artes.',
      );
      return;
    }
    final choice = await showDialog<_DeckArtChoice>(
      context: context,
      builder: (_) => _DeckArtDialog(
        row: DeckCard(newDeckId(), card, 1),
        catalog: widget.catalog,
        previewBuilder: widget.preview,
        openLiga: widget.openLiga == null ? null : () => widget.openLiga!(card),
      ),
    );
    if (!mounted || choice == null) return;
    final picked = choice.art;
    if (picked == null) return;
    final key = deckCatalogKey(card);
    setState(() {
      final list = [..._cards];
      if (index < list.length && deckCatalogKey(list[index]) == key) {
        list[index] = picked;
        _cards = list;
        if (widget.multiple && _selected[key]?.source == card.source) {
          _selected[key] = picked;
        }
      }
    });
  }

  void _toggle(MesaCardArt card) {
    final key = deckCatalogKey(card);
    setState(() {
      if (_selected[key]?.source == card.source) {
        _selected.remove(key);
        if (_selected.isEmpty) _expanded = false;
      } else if (_selected.length < 100 || _selected.containsKey(key)) {
        _selected[key] = card;
      } else {
        _error = 'Selecione até 100 cartas por vez.';
      }
    });
  }

  late final _query = TextEditingController(text: widget.initialQuery);
  final _focus = FocusNode();
  final _suggestionsScroll = ScrollController();
  final _resultsScroll = ScrollController();
  bool _busy = false;
  bool _scanBusy = false;
  int _scanEpoch = 0;
  int _generation = 0;
  String? _error;
  bool _searched = false;
  List<MesaCardArt> _cards = const [];
  List<String> _suggestions = const [];
  Timer? _suggestDebounce;
  bool _suggesting = false;
  final _selected = <String, MesaCardArt>{};

  @override
  void dispose() {
    _scanEpoch++;
    _generation++;
    _suggestDebounce?.cancel();
    _suggestionsScroll.dispose();
    _resultsScroll.dispose();
    _drawerScroll.dispose();
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  void _clearQuery() {
    _suggestDebounce?.cancel();
    setState(() {
      _generation++;
      _query.clear();
      _error = null;
      _searched = false;
      _cards = const [];
      _suggestions = const [];
      _suggesting = false;
    });
    _focus.requestFocus();
  }

  void _editQuery(String text) {
    _suggestDebounce?.cancel();
    final canSuggest = text.trim().runes.length >= 3;
    final cached = canSuggest
        ? widget.catalog.cachedCardSuggestions(text)
        : null;
    setState(() {
      _generation++;
      _error = null;
      _suggestions = cached ?? const [];
      _suggesting = canSuggest && cached == null;
    });
    if (!_suggesting) return;
    final generation = _generation;
    bool current() => mounted && generation == _generation && _suggesting;
    _suggestDebounce = Timer(const Duration(milliseconds: 200), () async {
      if (!current()) return;
      final names = await widget.catalog.suggestCardNames(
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

  Future<void> _selectSuggestion(String name) async {
    _query.text = name;
    await _search();
  }

  Future<void> _scanCard() async {
    if (_scanBusy || _busy) return;
    final epoch = ++_scanEpoch;
    final generation = _generation;
    bool current() =>
        mounted && epoch == _scanEpoch && generation == _generation;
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
      final query = await showCardScanReviewDialog(
        context,
        candidates: candidates,
        error: error,
      );
      if (!current() || query == null || !validScanName(query)) return;
      _query.text = query;
      await _search();
    } finally {
      if (mounted) setState(() => _scanBusy = false);
    }
  }

  Future<void> _search() async {
    final text = _query.text.trim();
    if (_busy || text.isEmpty) return;
    _suggestDebounce?.cancel();
    FocusScope.of(context).unfocus();
    setState(() {
      _generation++;
      _busy = true;
      _error = null;
      _searched = true;
      _cards = const [];
      _suggestions = const [];
      _suggesting = false;
    });
    final generation = _generation;
    try {
      final cards = await widget.catalog.search(
        text,
        catalog: true,
        includeOracleText: true,
      );
      if (mounted && generation == _generation) {
        setState(() => _cards = cards);
      }
    } on MesaArtSearchProblem catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = error.message);
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = 'Não foi possível buscar. Tente novamente.');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  Widget _suggestionPanel(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      key: const ValueKey('deck-card-suggestions'),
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
              child: Scrollbar(
                controller: _suggestionsScroll,
                thumbVisibility: _suggestions.length > 3,
                child: SingleChildScrollView(
                  controller: _suggestionsScroll,
                  primary: false,
                  padding: EdgeInsets.only(
                    right: _suggestions.length > 3 ? 8 : 0,
                  ),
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
            ),
        ],
      ),
    );
  }

  Future<void> _confirmCandidate(MesaCardArt card) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(card.name),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(height: 260, child: widget.preview!(card)),
            Text(card.editionName ?? card.source.path),
            Text(card.typeLine ?? ''),
            const Text(
              'Substituir o nome ou a edição da linha pendente por esta carta? A quantidade e a seção não mudam.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Usar esta carta'),
          ),
        ],
      ),
    );
    if (mounted && approved == true) Navigator.pop(context, card);
  }

  bool _expanded = false;
  final _drawerScroll = ScrollController();

  void _zoom(MesaCardArt card) {
    showDialog<void>(
      context: context,
      builder: (dialog) => Dialog(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InteractiveViewer(
                maxScale: 4,
                child: AspectRatio(
                  aspectRatio: 63 / 88,
                  child: _deckArtPreview(card, null),
                ),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Fechar'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _result(int index) {
    final card = _cards[index];
    final selected = _selected[deckCatalogKey(card)]?.source == card.source;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Material(
        type: MaterialType.transparency,
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(
              color: selected ? colors.primary : colors.outlineVariant,
            ),
          ),
          tileColor: selected
              ? colors.primaryContainer.withValues(alpha: .25)
              : null,
          onTap: _busy
              ? null
              : () {
                  if (widget.multiple) {
                    _toggle(card);
                  } else if (widget.confirmOnSelect && widget.preview != null) {
                    _confirmCandidate(card);
                  } else {
                    Navigator.pop(context, card);
                  }
                },
          title: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.preview != null) ...[
                Semantics(
                  button: true,
                  label: 'Ampliar ${card.name}',
                  child: InkWell(
                    key: ValueKey('deck-search-preview-$index'),
                    onTap: () => _zoom(card),
                    child: SizedBox(
                      width: 80,
                      height: 112,
                      child: widget.preview!(card),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            card.name,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        if (widget.multiple)
                          Checkbox(
                            value: selected,
                            onChanged: _busy ? null : (_) => _toggle(card),
                          ),
                      ],
                    ),
                    for (final line in [card.editionName, card.typeLine])
                      if (line != null)
                        Text(line, style: theme.textTheme.bodySmall),
                    Wrap(
                      children: [
                        IconButton(
                          key: ValueKey('deck-search-art-$index'),
                          tooltip: 'Outras artes: ${card.name}',
                          icon: const Icon(Icons.image_outlined),
                          onPressed: _busy
                              ? null
                              : () => _pickArtFor(index, card),
                        ),
                        if (widget.openLiga != null)
                          IconButton(
                            tooltip: 'Ver na LigaMagic: ${card.name}',
                            icon: const Icon(Icons.local_offer_outlined),
                            onPressed: () => widget.openLiga!(card),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _drawer(double height) {
    final entries = _selected.entries.toList();
    final count = entries.length;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          key: const Key('deck-selection-drawer'),
          onPressed: () {
            _focus.unfocus();
            setState(() => _expanded = !_expanded);
          },
          child: Row(
            children: [
              Expanded(
                child: Text(
                  count == 1
                      ? '1 carta selecionada'
                      : '$count cartas selecionadas',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(_expanded ? Icons.expand_more : Icons.expand_less),
            ],
          ),
        ),
        if (_expanded && height >= 250)
          SizedBox(
            height: (height * .4 - 56).clamp(0.0, count * 64.0).toDouble(),
            child: Scrollbar(
              controller: _drawerScroll,
              child: ListView.builder(
                key: const Key('deck-selection-list'),
                controller: _drawerScroll,
                itemCount: count,
                itemBuilder: (_, index) {
                  final entry = entries[index];
                  final card = entry.value;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: widget.preview == null
                        ? null
                        : SizedBox(
                            width: 36,
                            height: 50,
                            child: widget.preview!(card),
                          ),
                    title: Text(
                      card.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: IconButton(
                      tooltip: 'Remover ${card.name}',
                      icon: const Icon(Icons.close),
                      onPressed: _busy
                          ? null
                          : () => setState(() {
                              _selected.remove(entry.key);
                              if (_selected.isEmpty) _expanded = false;
                            }),
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 532, maxHeight: 680),
      child: LayoutBuilder(
        builder: (context, bounds) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Scrollbar(
                  controller: _resultsScroll,
                  child: ListView(
                    controller: _resultsScroll,
                    shrinkWrap: _selected.isEmpty && _cards.isEmpty,
                    padding: EdgeInsets.zero,
                    children: [
                      Text(
                        widget.multiple
                            ? 'Buscar e selecionar cartas'
                            : 'Buscar carta',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _query,
                              focusNode: _focus,
                              maxLength: 80,
                              textInputAction: TextInputAction.search,
                              decoration: InputDecoration(
                                labelText: 'Nome da carta',
                                counterText: '',
                                prefixIcon: const Icon(Icons.search),
                                suffixIcon: _query.text.isEmpty || _busy
                                    ? null
                                    : IconButton(
                                        key: const ValueKey(
                                          'deck-card-search-clear',
                                        ),
                                        tooltip: 'Limpar nome',
                                        icon: const Icon(Icons.close),
                                        onPressed: _clearQuery,
                                      ),
                              ),
                              enabled: !_busy,
                              onChanged: _editQuery,
                              onSubmitted: (_) => _search(),
                            ),
                          ),
                          if (widget.captureCard != null ||
                              cardScannerSupported) ...[
                            const SizedBox(width: 4),
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: IconButton(
                                key: const ValueKey('deck-card-scan'),
                                tooltip: 'Fotografar carta',
                                onPressed: _busy || _scanBusy
                                    ? null
                                    : _scanCard,
                                icon: const Icon(Icons.photo_camera_outlined),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (_suggesting || _suggestions.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _suggestionPanel(context),
                      ],
                      const SizedBox(height: 8),
                      Center(
                        child: FilledButton(
                          onPressed: _busy ? null : _search,
                          child: const Text('Pesquisar'),
                        ),
                      ),
                      if (_busy) const LinearProgressIndicator(),
                      if (_error != null) Text(_error!),
                      if (_searched &&
                          !_busy &&
                          _error == null &&
                          _cards.isEmpty)
                        const Text('Nenhuma carta encontrada.'),
                      for (var i = 0; i < _cards.length; i++) _result(i),
                    ],
                  ),
                ),
              ),
              if (widget.multiple && _selected.isNotEmpty)
                _drawer(bounds.maxHeight),
              OverflowBar(
                spacing: 8,
                alignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Cancelar'),
                  ),
                  if (widget.multiple)
                    FilledButton(
                      key: const Key('deck-add-selection-confirm'),
                      onPressed: _selected.isEmpty || _busy
                          ? null
                          : () => Navigator.pop(
                              context,
                              List<MesaCardArt>.unmodifiable(_selected.values),
                            ),
                      child: Text('Adicionar ${_selected.length}'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _DeckImportDialog extends StatefulWidget {
  const _DeckImportDialog({
    required this.catalog,
    required this.search,
    required this.preview,
  });
  final DeckImportCatalog catalog;
  final MesaArtSearch search;
  final Widget Function(MesaCardArt) preview;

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

  Future<void> _pickTextFile() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(
            label: 'Listas TXT',
            extensions: ['txt'],
            mimeTypes: ['text/plain'],
          ),
        ],
      );
      if (file == null || !mounted) return;
      final text = await readDeckImportText(file.name, file.openRead());
      if (!mounted) return;
      setState(() {
        _list.text = text;
        _generation++;
        _review = null;
        _error = null;
      });
    } on FormatException catch (error) {
      if (mounted) {
        setState(() {
          _review = null;
          _error = error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _review = null;
          _error = 'Não foi possível abrir o arquivo TXT.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
    final previous = _review;
    final generation = ++_generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    bool current() => mounted && generation == _generation;
    try {
      final review = await widget.catalog.resolve(
        parsed,
        stillCurrent: current,
        previous: previous,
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

  Future<void> _resolveRow(int index) async {
    final review = _review;
    if (_busy || review == null || review.rows[index].card != null) return;
    final generation = _generation;
    final card = await showDialog<MesaCardArt>(
      context: context,
      builder: (_) => _DeckCardSearch(
        catalog: widget.search,
        initialQuery: review.rows[index].line.name,
        preview: widget.preview,
        confirmOnSelect: true,
      ),
    );
    if (card == null ||
        !mounted ||
        generation != _generation ||
        !identical(review, _review)) {
      return;
    }
    try {
      final next = review.chooseCandidate(index, card);
      setState(() {
        _review = next;
        _error = null;
      });
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  Future<void> _saveResolved() async {
    final review = _review;
    final partial = review?.resolvedOnly;
    if (_busy || !_validName || review == null || partial == null) return;
    final generation = _generation;
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Salvar apenas cartas resolvidas?'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${partial.count} cartas serão importadas. As linhas abaixo ficarão de fora; copie-as se quiser resolver depois.',
            ),
            const SizedBox(height: 8),
            SelectableText(
              review.unresolved.map((row) => row.line.label).join('\n'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Voltar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Confirmar importação parcial'),
          ),
        ],
      ),
    );
    if (!mounted ||
        approved != true ||
        generation != _generation ||
        !identical(review, _review) ||
        !_validName) {
      return;
    }
    try {
      Navigator.pop(context, partial.newDeck(_name.text));
    } on FormatException catch (error) {
      setState(() => _error = error.message);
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
                labelText: 'Cole a lista (Moxfield, MTGO ou Arena)',
                hintText: 'Commander\n1 Nome (ABC) 123 *F*\nDeck\n4 Nome da carta\nSideboard\n1 Outra carta\nConsidering\n1 Carta em avaliação',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {
                _generation++;
                _review = null;
                _error = null;
              }),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _pickTextFile,
              icon: const Icon(Icons.attach_file),
              label: const Text('Importar .txt'),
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
                '${review.complete ? 'Confira antes de salvar.' : 'Há itens a resolver. Consulte novamente só os pendentes ou edite a lista.'}',
              ),
              if (!_validName)
                const Text('Informe um nome de até 80 caracteres para salvar.'),
              if (!review.complete && review.resolvedOnly == null)
                const Text(
                  'Resolva os comandantes pendentes e confirme ao menos uma carta do deck ativo.',
                ),
              for (final (index, row) in review.rows.indexed)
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
                            : row.line.considering
                            ? ' • Em avaliação'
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
                      if (row.card == null)
                        TextButton.icon(
                          onPressed: _busy ? null : () => _resolveRow(index),
                          icon: const Icon(Icons.search),
                          label: const Text('Escolher carta'),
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
        if (review?.resolvedOnly != null)
          OutlinedButton(
            onPressed: _busy || !_validName ? null : _saveResolved,
            child: const Text('Salvar cartas resolvidas'),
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
