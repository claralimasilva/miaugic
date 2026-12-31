import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

class MesaDiceDialog extends StatefulWidget {
  const MesaDiceDialog({super.key, this.random, this.preload});

  final math.Random? random;
  final Future<bool> Function(BuildContext, List<String>)? preload;

  @override
  State<MesaDiceDialog> createState() => _MesaDiceDialogState();
}

class _MesaDiceDialogState extends State<MesaDiceDialog>
    with SingleTickerProviderStateMixin {
  static const _sides = [4, 6, 8, 10, 12, 20, 100];
  int _die = 20;
  int _quantity = 1;
  List<int>? _results;
  bool _rolling = false;
  bool _showAnimation = false;
  final _atlases = <int, Future<bool>>{};
  final _availableAtlases = <int>{};
  late final AnimationController _animation;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );
  }

  late final math.Random _random = widget.random ?? _newRandom();

  static math.Random _newRandom() {
    try {
      return math.Random.secure();
    } on UnsupportedError {
      return math.Random();
    }
  }

  void _changeQuantity(int delta) {
    setState(() {
      _quantity = (_quantity + delta).clamp(1, 10).toInt();
      _results = null;
    });
  }

  String _rollSheet(int side) => 'assets/dice/d$side/roll.png';
  String _resultSheet(int side) => 'assets/dice/d$side/results.png';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_preloadAtlases(_die));
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  Future<bool> _preload(List<String> paths) async {
    try {
      final injected = widget.preload;
      if (injected != null) {
        return await injected(context, paths);
      }
      var ok = true;
      await Future.wait([
        for (final path in paths)
          precacheImage(
            AssetImage(path),
            context,
            onError: (_, _) => ok = false,
          ),
      ]);
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _preloadAtlases(int side) =>
      _atlases.putIfAbsent(side, () async {
        final ready = await _preload([_rollSheet(side), _resultSheet(side)]);
        if (ready && mounted) setState(() => _availableAtlases.add(side));
        return ready;
      });

  void _selectDie(int side) {
    if (_rolling) return;
    setState(() {
      _die = side;
      _results = null;
    });
    unawaited(_preloadAtlases(side));
  }

  Future<void> _roll() async {
    if (_rolling) return;
    final side = _die;
    // Draw once before animation. Frames never choose, change or reroll it.
    final drawn = List.generate(_quantity, (_) => _random.nextInt(side) + 1);
    if (MediaQuery.disableAnimationsOf(context)) {
      setState(() => _results = drawn);
      return;
    }
    setState(() {
      _results = null;
      _rolling = true;
    });
    final ready = await _preloadAtlases(side);
    if (!mounted) return;
    if (ready && !MediaQuery.disableAnimationsOf(context)) {
      setState(() => _showAnimation = true);
      try {
        await _animation.forward(from: 0).orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (!mounted) return;
    setState(() {
      _rolling = false;
      _showAnimation = false;
      _results = drawn;
    });
  }

  Widget _pixelImage(
    String path, {
    required double width,
    required double height,
  }) => Image.asset(
    path,
    width: width,
    height: height,
    fit: BoxFit.contain,
    filterQuality: FilterQuality.none,
    gaplessPlayback: true,
    excludeFromSemantics: true,
    errorBuilder: (_, _, _) => SizedBox(
      width: width,
      height: height,
      child: const Icon(Icons.casino_outlined),
    ),
  );

  // Atlas cells are clipped at exact positions, with no interpolated pixels.
  // The 4×3 roll sheet and 10-column result sheet use the same cell aspect.
  Widget _spriteCell({
    required String path,
    required int index,
    required int columns,
    required int rows,
    required double width,
    required double height,
  }) => SizedBox(
    width: width,
    height: height,
    child: Stack(
      clipBehavior: Clip.hardEdge,
      children: [
        Positioned(
          left: -(index % columns) * width,
          top: -(index ~/ columns) * height,
          width: columns * width,
          height: rows * height,
          child: Image.asset(
            path,
            fit: BoxFit.fill,
            filterQuality: FilterQuality.none,
            gaplessPlayback: true,
            excludeFromSemantics: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      ],
    ),
  );

  double _faceHeight(BuildContext context, double preferred) {
    final available = MediaQuery.sizeOf(context).width - 128;
    final ratio = _die == 100 ? 2.0 : 1.0;
    return math
        .min(preferred, available / ratio)
        .clamp(32.0, preferred)
        .toDouble();
  }

  Widget _resultFace(int value, double height) {
    final width = _die == 100 ? height * 2 : height;
    if (!_availableAtlases.contains(_die)) {
      return SizedBox(
        width: width,
        height: height,
        child: const Icon(Icons.casino_outlined, size: 36),
      );
    }
    return _spriteCell(
      path: _resultSheet(_die),
      index: value - 1,
      columns: 10,
      rows: (_die + 9) ~/ 10,
      width: width,
      height: height,
    );
  }

  @override
  Widget build(BuildContext context) {
    final results = _results;
    final resultHeight = _faceHeight(context, 104);
    final animationHeight = _faceHeight(context, 160);
    return AlertDialog(
      title: const Text('Rolar dados'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 6,
            children: [
              for (final sides in _sides)
                ChoiceChip(
                  label: Text('d$sides'),
                  selected: _die == sides,
                  avatar: _pixelImage(
                    'assets/dice/d$sides/icon.png',
                    width: 24,
                    height: 24,
                  ),
                  onSelected: _rolling ? null : (_) => _selectDie(sides),
                ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Diminuir quantidade de dados',
                onPressed: _rolling || _quantity == 1
                    ? null
                    : () => _changeQuantity(-1),
                icon: const Icon(Icons.remove),
              ),
              Flexible(
                child: Text(
                  '$_quantity dado${_quantity == 1 ? '' : 's'}',
                  textAlign: TextAlign.center,
                ),
              ),
              IconButton(
                tooltip: 'Aumentar quantidade de dados',
                onPressed: _rolling || _quantity == 10
                    ? null
                    : () => _changeQuantity(1),
                icon: const Icon(Icons.add),
              ),
            ],
          ),
          FilledButton.icon(
            onPressed: _rolling ? null : _roll,
            icon: const Icon(Icons.casino_outlined),
            label: const Text('Rolar'),
          ),
          if (_rolling) ...[
            const SizedBox(height: 12),
            if (_showAnimation)
              AnimatedBuilder(
                animation: _animation,
                builder: (context, child) {
                  final frame = (_animation.value * 12)
                      .floor()
                      .clamp(0, 11)
                      .toInt();
                  return _spriteCell(
                    path: _rollSheet(_die),
                    index: frame,
                    columns: 4,
                    rows: 3,
                    width: _die == 100 ? animationHeight * 2 : animationHeight,
                    height: animationHeight,
                  );
                },
              )
            else
              const CircularProgressIndicator(),
          ],
          if (results != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: [
                for (final (index, value) in results.indexed)
                  Semantics(
                    key: ValueKey('mesa-die-result-$index'),
                    label: 'd$_die, resultado $value',
                    excludeSemantics: true,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _resultFace(value, resultHeight),
                        Text(
                          '$value',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            Text(
              'Total: ${results.fold<int>(0, (sum, value) => sum + value)}',
              style: Theme.of(context).textTheme.titleLarge,
              key: const ValueKey('mesa-dice-total'),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _rolling ? null : () => Navigator.pop(context),
          child: const Text('Fechar'),
        ),
      ],
    );
  }
}

/// One die per table seat. All animations share the same 800 ms interval;
/// the random result is chosen beforehand, independently of the animation.
class MesaOpeningDie extends StatelessWidget {
  const MesaOpeningDie({super.key, required this.value, required this.rolling});

  final int value;
  final bool rolling;

  Widget _cell(String path, int index, int columns, int rows) {
    const size = 76.0;
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            left: -(index % columns) * size,
            top: -(index ~/ columns) * size,
            width: columns * size,
            height: rows * size,
            child: Image.asset(
              path,
              fit: BoxFit.fill,
              filterQuality: FilterQuality.none,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const Icon(Icons.casino_outlined),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => rolling
      ? TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: const Duration(milliseconds: 800),
          builder: (_, progress, _) => _cell(
            'assets/dice/d20/roll.png',
            (progress * 12).floor().clamp(0, 11).toInt(),
            4,
            3,
          ),
        )
      : Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _cell('assets/dice/d20/results.png', value - 1, 10, 2),
            Text(
              '$value',
              style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.bold,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        );
}
