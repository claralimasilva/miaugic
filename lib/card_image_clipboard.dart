import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Android clipboard stores a private, temporary content URI to a PNG. Only
/// already-decoded pixels are accepted: this code cannot fetch or copy a URL.
class CardImageClipboard {
  static const channel = MethodChannel('com.clara.miaugic/card_clipboard');
  static const maxBytes = 8 * 1024 * 1024;
  static const maxSide = 4096;
  static const maxPixels = 8 * 1024 * 1024;
  static bool _copying = false;

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> copyImage(ui.Image image) async {
    if (!supported) {
      throw const FormatException(
        'Cópia de imagem indisponível nesta plataforma.',
      );
    }
    if (_copying) throw const FormatException('Aguarde a cópia em andamento.');
    if (image.width > maxSide ||
        image.height > maxSide ||
        image.width * image.height > maxPixels) {
      throw const FormatException('Imagem grande demais para copiar.');
    }
    final snapshot = image.clone();
    _copying = true;
    try {
      final data = await snapshot.toByteData(format: ui.ImageByteFormat.png);
      if (data == null || data.lengthInBytes > maxBytes) {
        throw const FormatException('Não foi possível preparar esta imagem.');
      }
      await channel.invokeMethod<void>(
        'copyPng',
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      snapshot.dispose();
      _copying = false;
    }
  }
}

/// Use on the actual Image frame, not on its URL. Flutter's decoded Android
/// Image child is RawImage when excludeFromSemantics is true. Fail closed if
/// a different rendering path cannot supply the exact frame.
Widget cardClipboardFrameBuilder(
  BuildContext context,
  Widget child,
  int? frame,
  bool wasSynchronouslyLoaded,
) => CardCopyFrame(
  image: frame != null && child is RawImage ? child.image : null,
  child: child,
);

class CardCopyFrame extends StatelessWidget {
  const CardCopyFrame({super.key, required this.image, required this.child});

  final ui.Image? image;
  final Widget child;

  Future<void> _copy(BuildContext context) async {
    final selected = image;
    String message;
    if (selected == null) {
      message = 'A imagem ainda não está disponível para copiar.';
    } else {
      try {
        await CardImageClipboard.copyImage(selected);
        message = 'Imagem copiada. Cole em um aplicativo que aceite imagens.';
      } on FormatException catch (error) {
        message = error.message;
      } catch (_) {
        message = 'Não foi possível copiar a imagem.';
      }
    }
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!CardImageClipboard.supported) return child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () => unawaited(_copy(context)),
      child: child,
    );
  }
}
