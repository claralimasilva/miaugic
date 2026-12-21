import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mesa_card_art.dart';
import 'mesa_results.dart';

const mesaGroupsStorageKey = 'miaugic.mesao.grupos.v1';
const _maxGroups = 24;
const _nameLimit = 40;

String? _normalizeGroupName(String raw) {
  final name = raw.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), ' ').trim();
  return name.isEmpty || name.runes.length > _nameLimit ? null : name;
}

class MesaGroupSeat {
  const MesaGroupSeat({
    this.name,
    this.art,
    this.partnerArt,
    this.hasPartner = false,
  });

  final String? name;
  final MesaCardArt? art, partnerArt;
  final bool hasPartner;

  Map<String, Object?> toJson() => {
    if (name != null) 'name': name,
    if (art != null) 'art': art!.toJson(),
    if (hasPartner) 'hasPartner': true,
    if (hasPartner && partnerArt != null) 'partnerArt': partnerArt!.toJson(),
  };

  static MesaGroupSeat? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final hasPartner = raw['hasPartner'] == true;
    return MesaGroupSeat(
      name: normalizeMesaPlayerName(name is String ? name : null),
      art: MesaCardArt.fromJson(raw['art']),
      hasPartner: hasPartner,
      partnerArt: hasPartner ? MesaCardArt.fromJson(raw['partnerArt']) : null,
    );
  }
}

class MesaGroup {
  MesaGroup(this.id, this.name, Iterable<MesaGroupSeat> seats)
    : seats = List.unmodifiable(seats);

  final String id, name;
  final List<MesaGroupSeat> seats;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'seats': seats.map((seat) => seat.toJson()).toList(),
  };

  static MesaGroup? fromJson(Object? raw) {
    if (raw is! Map ||
        raw['id'] is! String ||
        raw['name'] is! String ||
        raw['seats'] is! List) {
      return null;
    }
    final id = raw['id'] as String;
    final name = _normalizeGroupName(raw['name'] as String);
    final source = raw['seats'] as List;
    if (!RegExp(r'^[0-9]{1,20}$').hasMatch(id) ||
        name == null ||
        source.length < 2 ||
        source.length > 6) {
      return null;
    }
    final seats = source.map(MesaGroupSeat.fromJson).nonNulls.toList();
    if (seats.length != source.length) return null;
    return MesaGroup(id, name, seats);
  }
}

class MesaGroupsStore {
  const MesaGroupsStore(this.preferences);

  final SharedPreferences preferences;

  List<MesaGroup> read() {
    final raw = preferences.getString(mesaGroupsStorageKey);
    if (raw == null) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) throw const FormatException('Mesões inválidos.');
    final seen = <String>{};
    return [
      for (final item in decoded.take(_maxGroups))
        if (MesaGroup.fromJson(item) case final group? when seen.add(group.id))
          group,
    ];
  }

  Future<bool> write(List<MesaGroup> groups) => preferences.setString(
    mesaGroupsStorageKey,
    jsonEncode(groups.take(_maxGroups).map((group) => group.toJson()).toList()),
  );
}

class MesaGroupsDialog extends StatefulWidget {
  const MesaGroupsDialog({
    super.key,
    required this.store,
    required this.roster,
    required this.canApply,
  });

  final MesaGroupsStore store;
  final List<MesaGroupSeat> roster;
  final bool canApply;

  @override
  State<MesaGroupsDialog> createState() => _MesaGroupsDialogState();
}

class _MesaGroupsDialogState extends State<MesaGroupsDialog> {
  var _groups = <MesaGroup>[];
  bool _busy = false;
  String? _error;
  bool _readFailed = false;

  @override
  void initState() {
    super.initState();
    try {
      _groups = widget.store.read();
    } catch (_) {
      _readFailed = true;
      _error = 'Não foi possível ler os mesões salvos.';
    }
  }

  Future<void> _persist(List<MesaGroup> next) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    var saved = false;
    try {
      saved = await widget.store.write(next);
    } catch (_) {
      // Don't replace the visible state unless the local write succeeded.
    }
    if (!mounted) return;
    setState(() {
      if (saved) {
        _groups = next;
      } else {
        _error = 'Não foi possível salvar a alteração neste aparelho.';
      }
      _busy = false;
    });
  }

  Future<void> _edit([MesaGroup? group]) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _MesaGroupNameDialog(group: group),
    );
    if (!mounted || name == null || _busy) return;
    if (group == null) {
      var stamp = DateTime.now().microsecondsSinceEpoch;
      while (_groups.any((item) => item.id == '$stamp')) {
        stamp++;
      }
      await _persist([MesaGroup('$stamp', name, widget.roster), ..._groups]);
    } else if (group.name != name) {
      await _persist([
        for (final item in _groups)
          if (item.id == group.id)
            MesaGroup(item.id, name, item.seats)
          else
            item,
      ]);
    }
  }

  Future<bool> _confirm({
    required String title,
    required String description,
    required String action,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(description),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _delete(MesaGroup group) async {
    final ok = await _confirm(
      title: 'Apagar “${group.name}”?',
      description: 'Só o grupo salvo será apagado. A mesa atual e os resultados não mudam.',
      action: 'Apagar mesão',
    );
    if (!mounted || !ok || _busy) return;
    await _persist(_groups.where((item) => item.id != group.id).toList());
  }

  Future<void> _apply(MesaGroup group) async {
    if (!widget.canApply) return;
    final ok = await _confirm(
      title: 'Trocar para “${group.name}”?',
      description: 'Os lugares e fundos serão trocados e os contadores da mesa voltarão ao início. Resultados guardados não mudam.',
      action: 'Trocar mesão',
    );
    if (mounted && ok) Navigator.pop(context, group);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: const Text('Mesões salvos'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Guarde os jogadores e seus fundos para voltar a jogar com o grupo.',
          ),
          if (!widget.canApply)
            const Text('Encerre a partida atual para trocar de mesão.'),
          if (_error case final error?) Text(error),
          if (_busy) const LinearProgressIndicator(),
          if (_groups.isEmpty && !_readFailed)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Nenhum mesão salvo ainda.'),
            ),
          if (_groups.length >= _maxGroups)
            const Text('Limite de 24 mesões. Apague um para salvar outro.'),
          for (final group in _groups)
            Padding(
              key: ValueKey('mesa-group-${group.id}'),
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.name,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    group.seats.indexed
                        .map(
                          (pair) =>
                              mesaPlayerDisplayName(pair.$2.name, pair.$1),
                        )
                        .join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Wrap(
                    children: [
                      TextButton(
                        onPressed: widget.canApply && !_busy
                            ? () => _apply(group)
                            : null,
                        child: const Text('Usar'),
                      ),
                      IconButton(
                        tooltip: 'Renomear este mesão',
                        onPressed: _busy ? null : () => _edit(group),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        tooltip: 'Apagar este mesão',
                        onPressed: _busy ? null : () => _delete(group),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
        FilledButton(
          onPressed: _busy || _readFailed || _groups.length >= _maxGroups
              ? null
              : () => _edit(),
          child: const Text('Salvar mesa atual'),
        ),
      ],
    ),
  );
}

class _MesaGroupNameDialog extends StatefulWidget {
  const _MesaGroupNameDialog({required this.group});

  final MesaGroup? group;

  @override
  State<_MesaGroupNameDialog> createState() => _MesaGroupNameDialogState();
}

class _MesaGroupNameDialogState extends State<_MesaGroupNameDialog> {
  late final _name = TextEditingController(text: widget.group?.name);
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, _normalizeGroupName(_name.text));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.group == null ? 'Salvar mesão' : 'Renomear mesão'),
    content: Form(
      key: _form,
      child: TextFormField(
        controller: _name,
        autofocus: true,
        maxLength: _nameLimit,
        decoration: const InputDecoration(labelText: 'Nome do mesão'),
        textInputAction: TextInputAction.done,
        validator: (name) => _normalizeGroupName(name ?? '') == null
            ? 'Informe um nome de até 40 caracteres.'
            : null,
        onFieldSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Salvar mesão')),
    ],
  );
}
