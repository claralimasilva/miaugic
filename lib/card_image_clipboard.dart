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

Future<void> copyCardImage(BuildContext context, ui.Image? image) async {
  String message;
  if (image == null) {
    message = 'A imagem ainda não está disponível para copiar.';
  } else {
    try {
      await CardImageClipboard.copyImage(image);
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

/// Optional subtree override so deck views can open a card action sheet
/// on long press while preserving access to the decoded PNG frame.
class CardLongPressInterceptor extends InheritedWidget {
  const CardLongPressInterceptor({
    super.key,
    required this.onLongPress,
    required super.child,
  });

  final void Function(BuildContext context, ui.Image? image) onLongPress;

  static void Function(BuildContext context, ui.Image? image)? of(
    BuildContext context,
  ) => context
      .dependOnInheritedWidgetOfExactType<CardLongPressInterceptor>()
      ?.onLongPress;

  @override
  bool updateShouldNotify(CardLongPressInterceptor oldWidget) =>
      onLongPress != oldWidget.onLongPress;
}

class CardCopyFrame extends StatelessWidget {
  const CardCopyFrame({super.key, required this.image, required this.child});

  final ui.Image? image;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final interceptor = CardLongPressInterceptor.of(context);
    if (interceptor != null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: () => interceptor(context, image),
        child: child,
      );
    }
    if (!CardImageClipboard.supported) return child;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: () => unawaited(copyCardImage(context, image)),
      child: child,
    );
  }
}

/// Network image wrapper that prevents Flutter's ImageCache from staying
/// poisoned with a failed ImageStreamCompleter after transient CDN errors.
class ResilientCardImage extends StatefulWidget {
  const ResilientCardImage({
    super.key,
    required this.url,
    this.cacheWidth,
    this.fit = BoxFit.contain,
    this.gaplessPlayback = true,
    this.excludeFromSemantics = true,
    this.frameBuilder,
    required this.errorBuilder,
  });

  final String url;
  final int? cacheWidth;
  final BoxFit fit;
  final bool gaplessPlayback;
  final bool excludeFromSemantics;
  final ImageFrameBuilder? frameBuilder;
  final ImageErrorWidgetBuilder errorBuilder;

  @override
  State<ResilientCardImage> createState() => _ResilientCardImageState();
}

class _ResilientCardImageState extends State<ResilientCardImage> {
  int _attempt = 0;
  bool _failed = false;
  bool _evictScheduled = false;
  Timer? _retryTimer;

  @override
  void didUpdateWidget(ResilientCardImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.cacheWidth != widget.cacheWidth) {
      _retryTimer?.cancel();
      _attempt = 0;
      _failed = false;
      _evictScheduled = false;
    } else if (_failed) {
      _failed = false;
      _evictScheduled = false;
      _attempt++;
    }
  }

  void _onError() {
    if (_evictScheduled) return;
    _evictScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _evictScheduled = false;
      if (!mounted) return;
      final provider = ResizeImage.resizeIfNeeded(
        widget.cacheWidth,
        null,
        NetworkImage(widget.url),
      );
      provider.evict();
      _failed = true;
      if (kReleaseMode && _attempt < 2 && !(_retryTimer?.isActive ?? false)) {
        final delay = Duration(milliseconds: 900 * (_attempt + 1));
        _retryTimer = Timer(delay, () {
          if (!mounted) return;
          setState(() {
            _failed = false;
            _attempt++;
          });
        });
      }
    });
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Image.network(
    widget.url,
    key: ValueKey('${widget.url}:${widget.cacheWidth}:$_attempt'),
    fit: widget.fit,
    gaplessPlayback: widget.gaplessPlayback,
    cacheWidth: widget.cacheWidth,
    excludeFromSemantics: widget.excludeFromSemantics,
    frameBuilder: widget.frameBuilder,
    errorBuilder: (context, error, stackTrace) {
      _onError();
      return widget.errorBuilder(context, error, stackTrace);
    },
  );
}
