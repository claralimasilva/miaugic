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

OverlayEntry? _activePopupNotice;
Timer? _activePopupNoticeTimer;
Timer? _activeSnackBarTimer;

void _clearPopupNotice() {
  _activePopupNoticeTimer?.cancel();
  _activePopupNoticeTimer = null;
  _activePopupNotice?.remove();
  _activePopupNotice = null;
}

/// Shows a short-lived notice. When a popup/dialog is open above [context],
/// renders on the root [Overlay] so the notice appears above the dialog scrim
/// instead of trapped behind it; otherwise uses [ScaffoldMessenger] and
/// enforces auto-dismiss even when Android accessibility flags are active.
void showMiaugicNotice(
  BuildContext context,
  String text, {
  SnackBarAction? action,
  Duration duration = const Duration(seconds: 3),
}) {
  if (!context.mounted) return;
  _clearPopupNotice();
  _activeSnackBarTimer?.cancel();
  _activeSnackBarTimer = null;

  final route = ModalRoute.of(context);
  final popupOpen = route is PopupRoute || route?.isCurrent == false;
  if (popupOpen) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay != null) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
      final safeBottom = MediaQuery.paddingOf(context).bottom;
      final message = Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: colors.onInverseSurface,
        ),
      );
      late final OverlayEntry entry;
      entry = OverlayEntry(
        builder: (_) => Positioned(
          left: 16,
          right: 16,
          // Leave the dialog header and its bottom action row accessible.
          bottom:
              (bottomInset > 0 ? bottomInset : safeBottom) +
              (action == null ? 16 : 112),
          child: IgnorePointer(
            ignoring: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: Material(
                  color: colors.inverseSurface,
                  elevation: 6,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () {
                      if (identical(_activePopupNotice, entry)) {
                        _clearPopupNotice();
                      }
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      child: action == null
                          ? message
                          : Row(
                              children: [
                                Expanded(child: message),
                                TextButton(
                                  onPressed: () {
                                    if (!identical(_activePopupNotice, entry)) {
                                      return;
                                    }
                                    _clearPopupNotice();
                                    if (context.mounted) action.onPressed();
                                  },
                                  child: Text(
                                    action.label,
                                    style: TextStyle(
                                      color: colors.inversePrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      _activePopupNotice = entry;
      overlay.insert(entry);
      if (kReleaseMode || action != null) {
        _activePopupNoticeTimer = Timer(duration, () {
          if (identical(_activePopupNotice, entry)) {
            _clearPopupNotice();
          }
        });
      }
      return;
    }
  }

  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        duration: duration,
        dismissDirection: DismissDirection.horizontal,
        action: action,
      ),
    );
  if (kReleaseMode) {
    _activeSnackBarTimer = Timer(duration, () {
      _activeSnackBarTimer = null;
      messenger.hideCurrentSnackBar();
    });
  }
}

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
    showMiaugicNotice(context, message);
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
    this.retryEnabled = kReleaseMode,
    required this.errorBuilder,
  });

  final String url;
  final int? cacheWidth;
  final BoxFit fit;
  final bool gaplessPlayback;
  final bool excludeFromSemantics;
  final ImageFrameBuilder? frameBuilder;
  final ImageErrorWidgetBuilder errorBuilder;
  final bool retryEnabled;

  @override
  State<ResilientCardImage> createState() => _ResilientCardImageState();
}

class _ResilientCardImageState extends State<ResilientCardImage> {
  static const _maxRetries = 2;
  int _attempt = 0;
  int _generation = 0;
  bool _failureHandled = false;
  Timer? _retryTimer;

  @override
  void didUpdateWidget(ResilientCardImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.cacheWidth != widget.cacheWidth) {
      _retryTimer?.cancel();
      _generation++;
      _attempt = 0;
      _failureHandled = false;
    }
  }

  void _onError() {
    // The same error builder can run on every parent rebuild.
    if (_failureHandled) return;
    _failureHandled = true;
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _generation) return;
      final provider = ResizeImage.resizeIfNeeded(
        widget.cacheWidth,
        null,
        NetworkImage(widget.url),
      );
      unawaited(provider.evict());
      if (!widget.retryEnabled || _attempt >= _maxRetries) return;
      final delay = Duration(milliseconds: 900 * (_attempt + 1));
      _retryTimer = Timer(delay, () {
        if (!mounted || generation != _generation || !widget.retryEnabled) {
          return;
        }
        setState(() {
          _failureHandled = false;
          _attempt++;
        });
      });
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

/// Frames a Magic card image at standard 63:88 aspect ratio, clipping white
/// scan corners and trimming faint outer corner pixels.
class CardArtFrame extends StatelessWidget {
  const CardArtFrame({super.key, required this.child, this.trim = 1.025});

  final Widget child;
  final double trim;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 63 / 88,
    child: LayoutBuilder(
      builder: (context, bounds) => ClipRRect(
        borderRadius: BorderRadius.circular(bounds.maxWidth * 0.048),
        child: Transform.scale(scale: trim, child: child),
      ),
    ),
  );
}

/// Derives Scryfall's `large` (672x936) image URL from a `normal` or `small`
/// Scryfall card image URL when possible; otherwise returns [url] unchanged.
String highResScryfallUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host != 'cards.scryfall.io') return url;
  final segments = [...uri.pathSegments];
  if (segments.isNotEmpty &&
      (segments.first == 'small' || segments.first == 'normal')) {
    segments[0] = 'large';
    return uri.replace(pathSegments: segments).toString();
  }
  return url;
}

/// Opens a fullscreen pinch-to-zoom viewer showing the card at high resolution.
Future<void> showHighResCardViewer(
  BuildContext context, {
  required String name,
  required String url,
  String? subtitle,
}) {
  final highResUrl = highResScryfallUrl(url);
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    builder: (dialogContext) {
      final theme = Theme.of(dialogContext);
      return Dialog.fullscreen(
        backgroundColor: Colors.black87,
        child: SafeArea(
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 56, 16, 48),
                  child: InteractiveViewer(
                    minScale: 1,
                    maxScale: 4,
                    child: Center(
                      child: CardArtFrame(
                        child: ResilientCardImage(
                          url: highResUrl,
                          fit: BoxFit.contain,
                          frameBuilder: cardClipboardFrameBuilder,
                          errorBuilder: (_, _, _) => highResUrl == url
                              ? const Icon(
                                  Icons.broken_image_outlined,
                                  color: Colors.white70,
                                  size: 48,
                                )
                              : ResilientCardImage(
                                  url: url,
                                  fit: BoxFit.contain,
                                  frameBuilder: cardClipboardFrameBuilder,
                                  errorBuilder: (_, _, _) => const Icon(
                                    Icons.broken_image_outlined,
                                    color: Colors.white70,
                                    size: 48,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 8,
                left: 16,
                right: 8,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Fechar',
                      color: Colors.white,
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(dialogContext),
                    ),
                  ],
                ),
              ),
              if (subtitle != null && subtitle.isNotEmpty)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 12,
                  child: Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Colors.white70,
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}
