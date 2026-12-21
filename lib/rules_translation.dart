import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';

/// Runs only on Android, on request. The official rule text is never uploaded.
class MiaugicRulesTranslation {
  static bool get available =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static const _channel = MethodChannel('com.clara.miaugic/rules_translation');

  static final _translated = <String, String>{};
  static Future<void>? _modelPreparation;

  static const _languages = [
    TranslateLanguage.english,
    TranslateLanguage.portuguese,
  ];

  static Future<bool> modelsReady() async {
    final manager = OnDeviceTranslatorModelManager();
    for (final language in _languages) {
      if (!await manager.isModelDownloaded(language.bcpCode)) return false;
    }
    return true;
  }

  static Future<void> _downloadModels() =>
      _channel.invokeMethod<void>('prepare');

  static Future<void> prepareModels() async {
    final preparation = _modelPreparation ??= _downloadModels();
    try {
      await preparation;
    } finally {
      if (identical(_modelPreparation, preparation)) _modelPreparation = null;
    }
  }

  static Future<String> translate(String text) async {
    if (!available || text.isEmpty || text.length > 8000) {
      throw StateError('Tradução não disponível para este trecho.');
    }
    final hit = _translated[text];
    if (hit != null) return hit;
    final result = await _channel.invokeMethod<String>('translate', text);
    if (result == null || result.trim().isEmpty) {
      throw StateError('Tradução vazia.');
    }
    if (_translated.length >= 64) _translated.remove(_translated.keys.first);
    return _translated[text] = result;
  }
}
