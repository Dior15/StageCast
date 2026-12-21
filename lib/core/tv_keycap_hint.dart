import 'package:flutter/material.dart';

import 'stage_theme.dart';

/// A single keycap-style remote shortcut hint (e.g. `[OK] HUD`).
class TvKeycapItem {
  const TvKeycapItem({required this.keyLabel, required this.actionLabel});

  final String keyLabel;
  final String actionLabel;
}

/// Non-focusable horizontal row of crisp Google TV remote keycap hints.
class TvKeycapHintBar extends StatelessWidget {
  const TvKeycapHintBar({
    super.key,
    required this.items,
    this.spacing = 12.0,
    this.alignment = WrapAlignment.start,
  });

  final List<TvKeycapItem> items;
  final double spacing;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    return Wrap(
      spacing: spacing,
      runSpacing: 6,
      alignment: alignment,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: items
          .map(
            (TvKeycapItem item) => Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2.5,
                  ),
                  decoration: BoxDecoration(
                    color: theme.stageSurfaceElevated,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: theme.hudBorderStrong,
                      width: 1.0,
                    ),
                  ),
                  child: Text(
                    item.keyLabel,
                    style: TextStyle(
                      color: theme.textPrimary,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  item.actionLabel,
                  style: TextStyle(
                    color: theme.textMuted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          )
          .toList(growable: false),
    );
  }
}
