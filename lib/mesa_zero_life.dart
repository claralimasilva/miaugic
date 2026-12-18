import 'package:material_ui/material_ui.dart';

const _phrases = [
  'ACABOU O SACHÊ',
  'SETE VIDAS, NÉ?',
  'MIAU EM PAUSA',
  'CADÊ O RONROM?',
  'PATINHAS PRO AR',
  'COCHILO TÁTICO',
];

String mesaZeroLifePhrase(int seat) => _phrases[(seat - 1) % _phrases.length];

/// Replaces the giant digit with a phrase and the real, smaller score.
/// This is visual only: taps pass through to the same seat controls.
class MesaZeroLifeCue extends StatelessWidget {
  const MesaZeroLifeCue({super.key, required this.seat, required this.life});

  final int seat, life;

  @override
  Widget build(BuildContext context) {
    final phrase = mesaZeroLifePhrase(seat);
    return IgnorePointer(
      child: Semantics(
        liveRegion: true,
        excludeSemantics: true,
        label: 'Vida do jogador $seat: $life. $phrase',
        child: LayoutBuilder(
          builder: (context, bounds) {
            final words = phrase.split(' ');
            const columns = [2, 1, 2, 1, 1, 1];
            final split = columns[(seat - 1) % columns.length];
            final phraseLines = [
              words.take(split).join(' '),
              words.skip(split).join(' '),
            ].join('\n');
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  flex: 3,
                  child: Center(
                    child: SizedBox(
                      width: bounds.maxWidth,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          phraseLines,
                          key: ValueKey('player-zero-life-$seat'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Color(0xffffd89d),
                            fontWeight: FontWeight.w900,
                            fontSize: 50,
                            height: .98,
                            letterSpacing: -.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '$life',
                        key: ValueKey('player-life-$seat'),
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 21,
                          height: 1,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
