import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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
