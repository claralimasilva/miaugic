import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('com.clara.miaugic/card_scanner');

bool get cardScannerSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Camera output is a short list of editable text guesses, never card IDs.
/// The photo is processed on the device and not exposed to Dart.
Future<List<String>?> captureCardNames() async {
  final result = await _channel.invokeListMethod<String>('capture');
  return result == null ? null : cardNameCandidates(result);
}

List<String> cardNameCandidates(Iterable<String> input) {
  final seen = <String>{};
  return [
    for (final raw in input.take(6))
      if (validScanName(raw.trim()) && seen.add(raw.trim().toLowerCase()))
        raw.trim(),
  ];
}

bool validScanName(String value) =>
    value.runes.length >= 2 &&
    value.runes.length <= 80 &&
    !value.runes.any((code) => code < 32 || (code >= 127 && code <= 159));

String cardScanFailureMessage(Object error) {
  if (error is PlatformException) {
    switch (error.code) {
      case 'camera':
        return 'Não foi possível abrir a câmera. Digite o nome da carta.';
      case 'image':
        return 'A câmera não entregou uma foto legível. Digite o nome da carta.';
      case 'recognition':
        return 'O reconhecimento local falhou. Digite o nome da carta.';
    }
  }
  return 'Não foi possível processar a foto. Digite o nome da carta.';
}

Future<String?> showCardScanReviewDialog(
  BuildContext context, {
  required List<String> candidates,
  String? error,
}) => showDialog<String>(
  context: context,
  builder: (_) => CardScanReview(candidates: candidates, error: error),
);

class CardScanReview extends StatefulWidget {
  const CardScanReview({super.key, required this.candidates, this.error});

  final List<String> candidates;
  final String? error;

  @override
  State<CardScanReview> createState() => _CardScanReviewState();
}

class _CardScanReviewState extends State<CardScanReview> {
  late final _name = TextEditingController(
    text: widget.candidates.firstOrNull ?? '',
  );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Conferir carta fotografada'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.error ?? 'Confira o nome antes de buscar. A foto não é enviada; a edição deve ser escolhida nos resultados.',
        ),
        if (widget.candidates.length > 1) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final candidate in widget.candidates)
                ActionChip(
                  label: Text(candidate),
                  onPressed: () => setState(() => _name.text = candidate),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('miaugic-card-scan-name'),
          controller: _name,
          maxLength: 80,
          decoration: InputDecoration(
            labelText: 'Nome da carta',
            counterText: '',
            suffixIcon: _name.text.isEmpty
                ? null
                : IconButton(
                    key: const ValueKey('miaugic-card-scan-clear'),
                    tooltip: 'Limpar nome',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _name.clear()),
                  ),
          ),
          onChanged: (_) => setState(() {}),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        key: const ValueKey('miaugic-card-scan-confirm'),
        onPressed: validScanName(_name.text.trim())
            ? () => Navigator.pop(context, _name.text.trim())
            : null,
        child: const Text('Buscar no Scryfall'),
      ),
    ],
  );
}
