import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'scryfall_set_glyphs.dart';

typedef CardsGuideSide = ({
  int? cents,
  String? code,
  String? number,
  String? name,
});

class CardsGuidePrice {
  const CardsGuidePrice._(this.normal, this.foil, this.observedAt, this.stale);
  final CardsGuideSide normal;
  final CardsGuideSide foil;
  final DateTime observedAt;
  final bool stale;

  static CardsGuideSide _side(Object? value) {
    if (value is! Map || !value.containsKey('priceCents')) {
      throw const FormatException();
    }
    final cents = value['priceCents'];
    final edition = value['edition'];
    if (cents == null && edition == null) {
      return (cents: null, code: null, number: null, name: null);
    }
    if (cents is! int || cents <= 0 || cents > 100000000 || edition is! Map) {
      throw const FormatException();
    }
    final code = edition['code'];
    final number = edition['number'];
    final name = edition['name'];
    if (code is! String ||
        !RegExp(r'^[A-Z0-9]{2,12}$').hasMatch(code) ||
        number is! String ||
        !RegExp(r'^[0-9][0-9A-Z-]{0,15}$').hasMatch(number) ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 120 ||
        RegExp(r'[\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]').hasMatch(name)) {
      throw const FormatException();
    }
    return (cents: cents, code: code, number: number, name: name);
  }

  factory CardsGuidePrice.parse(Object? value, String exactName) {
    if (value is! Map ||
        value['schema'] != 3 ||
        value['mode'] != 'cheapest_edition' ||
        value['name'] != exactName ||
        value['currency'] != 'BRL' ||
        value['prices'] is! Map ||
        value['observedAt'] is! String ||
        value['stale'] is! bool) {
      throw const FormatException();
    }
    final stamp = DateTime.tryParse(value['observedAt'] as String);
    if (stamp == null) throw const FormatException();
    final prices = value['prices'] as Map;
    return CardsGuidePrice._(
      _side(prices['normal']),
      _side(prices['foil']),
      stamp,
      value['stale'] as bool,
    );
  }
}

class CardsInlineGuide extends StatefulWidget {
  const CardsInlineGuide({super.key, required this.price, this.setSymbol});

  final CardsGuidePrice price;
  final Widget? Function(String editionCode)? setSymbol;

  @override
  State<CardsInlineGuide> createState() => _CardsInlineGuideState();
}

class _CardsInlineGuideState extends State<CardsInlineGuide> {
  late Future<Map<String, String>> _glyphs = _load();

  Future<Map<String, String>> _load() async {
    final glyphs = <String, String>{};
    if (widget.setSymbol != null) return glyphs;
    final codes = {widget.price.normal.code, widget.price.foil.code};
    for (final code in codes.nonNulls) {
      final svg = await ScryfallSetGlyphs.shared.resolve(code);
      if (svg != null) glyphs[code] = svg;
    }
    return glyphs;
  }

  @override
  void didUpdateWidget(CardsInlineGuide oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.price != widget.price ||
        oldWidget.setSymbol != widget.setSymbol) {
      _glyphs = _load();
    }
  }

  Widget _finish(
    BuildContext context,
    String finish,
    CardsGuideSide side,
    Map<String, String>? glyphs,
  ) {
    final cents = side.cents;
    if (cents == null) return Text('$finish · sem referência');
    final digits = (cents % 100).toString().padLeft(2, '0');
    final code = side.code!;
    final svg = glyphs?[code];
    const neutral = Icon(Icons.style_outlined, size: 18);
    final editionLabel = '${side.name} ($code) · nº ${side.number}';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text('$finish · R\$ ${cents ~/ 100},$digits')),
        const SizedBox(width: 4),
        Semantics(
          label: 'Edição do preço $finish: $editionLabel',
          child: Tooltip(
            message: editionLabel,
            triggerMode: TooltipTriggerMode.tap,
            excludeFromSemantics: true,
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: SizedBox.square(
                dimension: 18,
                child:
                    widget.setSymbol?.call(code) ??
                    (svg == null
                        ? neutral
                        : SvgPicture.string(
                            svg,
                            excludeFromSemantics: true,
                            colorFilter: ColorFilter.mode(
                              Theme.of(context).colorScheme.onSurface,
                              BlendMode.srcIn,
                            ),
                            placeholderBuilder: (_) => neutral,
                            errorBuilder: (_, _, _) => neutral,
                          )),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final local = widget.price.observedAt.toLocal();
    final labels = MaterialLocalizations.of(context);
    final date = labels.formatShortDate(local);
    final time = labels.formatTimeOfDay(TimeOfDay.fromDateTime(local));
    final style = Theme.of(context).textTheme.bodySmall;
    const details = 'Guia de preços. O valor não confirma oferta ou frete.';
    return FutureBuilder<Map<String, String>>(
      future: _glyphs,
      builder: (context, snapshot) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: [
              _finish(context, 'Normal', widget.price.normal, snapshot.data),
              _finish(context, 'Foil', widget.price.foil, snapshot.data),
            ],
          ),
          if (widget.price.stale)
            Text('Referência anterior em cache · $date, $time', style: style),
          Tooltip(
            message: details,
            triggerMode: TooltipTriggerMode.tap,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.info_outline, size: 14),
                const SizedBox(width: 4),
                Flexible(child: Text('Preço de referência', style: style)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
