import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'scryfall_set_glyphs.dart';

typedef LigaPriceLookup = Future<Object?> Function(Map<String, String> card);

Uri ligaMagicCardUrl(String name) => Uri.https('www.ligamagic.com.br', '/', {
  'view': 'cards/card',
  'show': '1',
  'card': name,
});

class LigaMagicDialog extends StatefulWidget {
  const LigaMagicDialog({
    super.key,
    required this.displayName,
    required this.catalogName,
    required this.printing,
    required this.lookup,
    required this.open,
    this.cheapestEdition = false,
    this.authorize,
    this.setSymbol,
  });

  final String displayName, catalogName;
  final Uri printing;
  final LigaPriceLookup? lookup;
  final Future<void> Function(Uri) open;
  final bool cheapestEdition;
  final Future<bool> Function()? authorize;

  /// Receives the selected set code, not the printing originally displayed.
  /// The resolver should only consult an authoritative, already cached icon.
  final Widget? Function(String editionCode)? setSymbol;

  @override
  State<LigaMagicDialog> createState() => _LigaMagicDialogState();
}

class _LigaMagicDialogState extends State<LigaMagicDialog> {
  String _finish = 'normal';
  bool _loading = false;
  String? _message;
  late bool _authorized = widget.authorize == null;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    final authorize = widget.authorize;
    if (widget.lookup == null || authorize == null) return;
    _checking = true;
    _checkAccess(authorize);
  }

  Future<void> _checkAccess(Future<bool> Function() authorize) async {
    var allowed = false;
    try {
      allowed = await authorize();
    } catch (_) {
      // Link-only mode for guests, expired sessions and unavailable pilots.
    }
    if (mounted) {
      setState(() {
        _checking = false;
        _authorized = allowed;
      });
    }
  }

  ({String code, String number, String name})? _edition;
  Future<String?>? _setGlyph;
  DateTime? _observedAt;
  bool _stale = false;

  Future<void> _estimate() async {
    final lookup = widget.lookup;
    final parts = widget.printing.pathSegments;
    if (!_authorized) return;
    if ((!widget.cheapestEdition && parts.length < 3) || lookup == null) {
      return;
    }
    setState(() {
      _loading = true;
      _message = null;
      _edition = null;
      _observedAt = null;
      _stale = false;
    });
    String updated;
    ({String code, String number, String name})? selected;
    DateTime? observedAt;
    var stale = false;
    try {
      final data = await lookup({
        'name': widget.catalogName,
        if (widget.cheapestEdition)
          'mode': 'cheapest_edition'
        else ...{
          'edition': parts[1].toLowerCase(),
          'collectorNumber': parts[2],
        },
        'finish': _finish,
      });
      if (data is! Map ||
          data['schema'] != (widget.cheapestEdition ? 2 : 1) ||
          data['currency'] != 'BRL' ||
          data['observedAt'] is! String ||
          DateTime.tryParse(data['observedAt'] as String) == null ||
          !data.containsKey('priceCents')) {
        throw const FormatException();
      }
      final value = data['priceCents'];
      if (widget.cheapestEdition) {
        observedAt = DateTime.parse(data['observedAt'] as String);
        stale = data['stale'] == true;
        if (data['mode'] != 'cheapest_edition' ||
            data['name'] != widget.catalogName ||
            data['finish'] != _finish) {
          throw const FormatException();
        }
        if (value != null) {
          final edition = data['edition'];
          if (edition is! Map ||
              edition['code'] is! String ||
              edition['number'] is! String ||
              edition['name'] is! String) {
            throw const FormatException();
          }
          final code = edition['code'] as String;
          final number = edition['number'] as String;
          final name = edition['name'] as String;
          if (!RegExp(r'^[A-Z0-9-]{2,12}$').hasMatch(code) ||
              !RegExp(r'^[0-9][0-9A-Z-]{0,15}$').hasMatch(number) ||
              name.isEmpty ||
              name.length > 120 ||
              RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]')
                  .hasMatch(name)) {
            throw const FormatException();
          }
          selected = (code: code, number: number, name: name);
        }
      }
      if (value == null) {
        updated = widget.cheapestEdition
            ? 'Nenhum preço de referência para este acabamento.'
            : 'Nenhum preço encontrado para esta edição e acabamento.';
      } else if (value is int && value > 0 && value <= 100000000) {
        final fraction = (value % 100).toString().padLeft(2, '0');
        updated = widget.cheapestEdition
            ? 'R\$ ${value ~/ 100},$fraction'
            : 'A partir de R\$ ${value ~/ 100},$fraction · sem frete';
      } else {
        throw const FormatException();
      }
    } catch (_) {
      selected = null;
      observedAt = null;
      stale = false;
      updated = 'Preço indisponível. Confira as ofertas na LigaMagic.';
    }
    if (mounted) {
      final edition = selected;
      setState(() {
        _loading = false;
        _message = updated;
        _edition = edition;
        _observedAt = observedAt;
        _stale = stale;
        _setGlyph = edition != null && widget.setSymbol == null
            ? ScryfallSetGlyphs.shared.resolve(edition.code)
            : null;
      });
    }
  }

  String _referenceTime(BuildContext context, DateTime observedAt) {
    final local = observedAt.toLocal();
    final labels = MaterialLocalizations.of(context);
    final date = labels.formatShortDate(local);
    final time = labels.formatTimeOfDay(TimeOfDay.fromDateTime(local));
    final description = _stale ? 'Referência anterior em cache' : 'Referência';
    return '$description · $date, $time';
  }

  @override
  Widget build(BuildContext context) {
    final parts = widget.printing.pathSegments;
    final hasPrinting = parts.length >= 3;
    final canEstimate =
        (widget.cheapestEdition || hasPrinting) &&
        widget.lookup != null &&
        _authorized;
    final edition = _edition;
    return AlertDialog(
      title: Text(widget.displayName),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasPrinting && !widget.cheapestEdition)
            Text('${parts[1].toUpperCase()} · nº ${parts[2]}'),
          if (canEstimate) ...[
            Wrap(
              spacing: 8,
              children: [
                for (final finish in ['normal', 'foil'])
                  ChoiceChip(
                    label: Text(finish == 'normal' ? 'Normal' : 'Foil'),
                    selected: _finish == finish,
                    onSelected: _loading
                        ? null
                        : (_) => setState(() {
                            _finish = finish;
                            _message = null;
                            _edition = null;
                            _observedAt = null;
                            _stale = false;
                          }),
                  ),
              ],
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_message case final message?)
              if (edition == null)
                Text(message)
              else ...[
                Row(
                  children: [
                    Text(message),
                    const SizedBox(width: 8),
                    Tooltip(
                      message:
                          '${edition.name} (${edition.code}) · nº ${edition.number}',
                      child: SizedBox.square(
                        dimension: 18,
                        child:
                            widget.setSymbol?.call(edition.code) ??
                            FutureBuilder<String?>(
                              future: _setGlyph,
                              builder: (context, snapshot) {
                                const fallback = Icon(
                                  Icons.style_outlined,
                                  size: 18,
                                );
                                final svg = snapshot.data;
                                if (svg == null) return fallback;
                                return SvgPicture.string(
                                  svg,
                                  excludeFromSemantics: true,
                                  placeholderBuilder: (_) => fallback,
                                  errorBuilder: (_, _, _) => fallback,
                                );
                              },
                            ),
                      ),
                    ),
                  ],
                ),
                const Text('Guia de preços · não confirma oferta ou frete.'),
              ],
            if (_observedAt case final date?)
              Text(_referenceTime(context, date)),
            TextButton(
              onPressed: _loading ? null : _estimate,
              child: const Text('Consultar preço'),
            ),
          ] else if (_checking)
            const LinearProgressIndicator(semanticsLabel: 'Verificando acesso')
          else
            const Text('Preço indisponível no app.'),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fechar'),
        ),
        TextButton(
          onPressed: () => widget.open(ligaMagicCardUrl(widget.catalogName)),
          child: const Text('Ver na LigaMagic'),
        ),
      ],
    );
  }
}
