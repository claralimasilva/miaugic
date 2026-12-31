import 'package:material_ui/material_ui.dart';

import 'deck_library.dart';

/// Exposed title strips work like a physical stack: every card is selectable,
/// but only the bottom artwork is rendered. This bounds image loads even when
/// a deck contains a long group of lands or creatures.
class DeckCardStack extends StatelessWidget {
  const DeckCardStack({
    super.key,
    required this.rows,
    required this.preview,
    required this.onOpen,
    required this.enabled,
    this.binderAvailable,
  });

  final List<DeckCard> rows;
  final Widget Function(DeckCard) preview;
  final ValueChanged<DeckCard> onOpen;
  final bool enabled;
  final int Function(DeckCard)? binderAvailable;

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++)
          Material(
            key: ValueKey('deck-stack-card-${rows[i].id}'),
            color: i.isEven
                ? colors.surfaceContainerHigh
                : colors.surfaceContainerHighest,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: const Radius.circular(10),
                bottom: i == rows.length - 1
                    ? const Radius.circular(10)
                    : Radius.zero,
              ),
              side: BorderSide(color: colors.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: enabled ? () => onOpen(rows[i]) : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Row(
                        children: [
                          Expanded(child: Text(rows[i].card.name)),
                          const SizedBox(width: 6),
                          Text(
                            '×${rows[i].quantity}',
                            style: theme.textTheme.labelSmall,
                          ),
                          if ((binderAvailable?.call(rows[i]) ?? 0) > 0) ...[
                            const SizedBox(width: 6),
                            Text(
                              'Na coleção: ${binderAvailable!(rows[i])}',
                              style: theme.textTheme.labelSmall,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (i == rows.length - 1)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                      child: AspectRatio(
                        aspectRatio: 63 / 88,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: preview(rows[i]),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
