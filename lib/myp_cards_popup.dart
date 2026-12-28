import 'package:material_ui/material_ui.dart';

import 'mesa_card_art.dart';
import 'myp_widget_host.dart';

const _mypName = 'MYP Cards';
final _widgetBuilderPage = Uri.https('mypcards.com', '/incorporar');
final _productId = RegExp(r'^[1-9][0-9]{0,9}$');
final _officialProduct = RegExp(
  r'^https://mypcards\.com/(?:magic|outros)/produto/([1-9][0-9]{0,9})/'
  r'([a-z0-9]+(?:-[a-z0-9]+)*)/?$',
);

class MypCardProduct {
  const MypCardProduct._(this.id, this.page);

  final String id;
  final Uri page;

  static MypCardProduct? parse(String input) {
    final value = input.trim();
    if (value.length > 300) return null;
    if (_productId.hasMatch(value)) {
      return MypCardProduct._(
        value,
        Uri.https('mypcards.com', '/incorporar', {'carta': value}),
      );
    }
    final match = _officialProduct.firstMatch(value);
    if (match == null) return null;
    return MypCardProduct._(match.group(1)!, Uri.parse(value));
  }
}

MypCardProduct? confirmedMypCardProduct(MesaCardArt card) {
  final parts = card.source.pathSegments;
  if (parts.length >= 4 &&
      parts[0] == 'card' &&
      parts[1] == 'c20' &&
      parts[2] == '252' &&
      card.catalogName == 'Sol Ring') {
    return MypCardProduct.parse(
      'https://mypcards.com/magic/produto/103350/anel-solar',
    );
  }
  if (parts.length >= 4 &&
      parts[0] == 'card' &&
      parts[1] == 'fic' &&
      parts[2] == '5' &&
      card.catalogName == "Tidus, Yuna's Guardian") {
    return MypCardProduct.parse(
      'https://mypcards.com/magic/produto/273501/tidus-yunas-guardian',
    );
  }
  return null;
}

Future<void> showMypCardsPopup(
  BuildContext context, {
  required MesaCardArt card,
  required Future<bool> Function(Uri) open,
  Widget Function(BuildContext, String)? widgetBuilder,
}) => showDialog<void>(
  context: context,
  builder: (_) => _MypCardsPopup(
    card: card,
    open: open,
    widgetBuilder: widgetBuilder ?? buildMypWidget,
  ),
);

class _MypCardsPopup extends StatefulWidget {
  const _MypCardsPopup({
    required this.card,
    required this.open,
    required this.widgetBuilder,
  });

  final MesaCardArt card;
  final Future<bool> Function(Uri) open;
  final Widget Function(BuildContext, String) widgetBuilder;

  @override
  State<_MypCardsPopup> createState() => _MypCardsPopupState();
}

class _MypCardsPopupState extends State<_MypCardsPopup> {
  late MypCardProduct? _product = confirmedMypCardProduct(widget.card);
  bool _editing = false;
  bool _manualProduct = false;
  String? _inputError;
  String? _openError;
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _useProduct() {
    final product = MypCardProduct.parse(_input.text);
    setState(() {
      _inputError = product == null
          ? 'Use um link de produto do MYP Cards.'
          : null;
      if (product != null) {
        _editing = false;
        _manualProduct = true;
        _product = product;
      }
    });
  }

  Future<void> _open(Uri url) async {
    setState(() => _openError = null);
    bool opened;
    try {
      opened = await widget.open(url);
    } catch (_) {
      opened = false;
    }
    if (mounted && !opened) {
      setState(() => _openError = 'Não foi possível abrir o MYP Cards.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = _product;
    final editing = product == null || _editing;
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Preços no MYP Cards'),
      scrollable: true,
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.card.name,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            if (editing) ...[
              const Text(
                'Escolha a edição no MYP Cards e cole o link ou ID do produto.',
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('miaugic-myp-product'),
                controller: _input,
                keyboardType: TextInputType.url,
                autocorrect: false,
                onSubmitted: (_) => _useProduct(),
                decoration: InputDecoration(
                  labelText: 'Link ou ID da edição',
                  errorText: _inputError,
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _useProduct,
                child: const Text('Mostrar widget'),
              ),
              TextButton(
                onPressed: () => _open(_widgetBuilderPage),
                child: const Text('Procurar edição no MYP Cards'),
              ),
            ] else ...[
              if (_manualProduct)
                const Text(
                  'Edição informada por você; confira a carta no MYP Cards.',
                ),
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: ColoredBox(
                  color: colors.surfaceContainerHighest,
                  child: SizedBox(
                    height: 250,
                    width: double.infinity,
                    key: ValueKey(product.id),
                    child: widget.widgetBuilder(context, product.id),
                  ),
                ),
              ),
              TextButton(
                onPressed: () => _open(product.page),
                child: const Text('Ver edição no MYP Cards'),
              ),
              TextButton(
                onPressed: () => setState(() {
                  _editing = true;
                  _input.clear();
                }),
                child: const Text('Trocar edição'),
              ),
            ],
            TextButton(
              onPressed: () => _open(Uri.https('mypcards.com', '/')),
              child: const Text('Fonte: $_mypName'),
            ),
            if (_openError case final error?) Text(error),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Fechar'),
        ),
      ],
    );
  }
}
