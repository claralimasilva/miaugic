import 'package:material_ui/material_ui.dart';

typedef LigaPriceLookup = Future<Object?> Function(Map<String, String> card);

Uri ligaMagicCardUrl(String name) => Uri.https('www.ligamagic.com.br', '/', {
  'view': 'cards/card',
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
  });

  final String displayName, catalogName;
  final Uri printing;
  final LigaPriceLookup? lookup;
  final Future<void> Function(Uri) open;

  @override
  State<LigaMagicDialog> createState() => _LigaMagicDialogState();
}

class _LigaMagicDialogState extends State<LigaMagicDialog> {
  String _finish = 'normal';
  bool _loading = false;
  String? _message;

  Future<void> _estimate() async {
    final lookup = widget.lookup;
    final parts = widget.printing.pathSegments;
    if (parts.length < 3 || lookup == null) return;
    setState(() {
      _loading = true;
      _message = null;
    });
    String updated;
    try {
      final data = await lookup({
        'name': widget.catalogName,
        'edition': parts[1].toLowerCase(),
        'collectorNumber': parts[2],
        'finish': _finish,
      });
      if (data is! Map ||
          data['schema'] != 1 ||
          data['currency'] != 'BRL' ||
          data['observedAt'] is! String ||
          DateTime.tryParse(data['observedAt'] as String) == null ||
          !data.containsKey('priceCents')) {
        throw const FormatException();
      }
      final value = data['priceCents'];
      if (value == null) {
        updated = 'Nenhum preço encontrado para esta edição e acabamento.';
      } else if (value is int && value > 0 && value <= 100000000) {
        final fraction = (value % 100).toString().padLeft(2, '0');
        updated = 'A partir de R\$ ${value ~/ 100},$fraction · sem frete';
      } else {
        throw const FormatException();
      }
    } catch (_) {
      updated = 'Preço indisponível. Confira as ofertas na LigaMagic.';
    }
    if (mounted) {
      setState(() {
        _loading = false;
        _message = updated;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final parts = widget.printing.pathSegments;
    final hasPrinting = parts.length >= 3;
    final canEstimate = hasPrinting && widget.lookup != null;
    return AlertDialog(
      title: Text(widget.displayName),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasPrinting)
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
                          }),
                  ),
              ],
            ),
            if (_loading) const LinearProgressIndicator(),
            if (_message case final message?) Text(message),
            TextButton(
              onPressed: _loading ? null : _estimate,
              child: const Text('Consultar preço'),
            ),
          ] else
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
