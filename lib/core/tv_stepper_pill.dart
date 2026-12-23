import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'stage_theme.dart';
import 'tv_motion.dart';

/// Compact 10-foot TV stepper control that minimizes D-pad focus stops.
///
/// Two interaction modes:
/// - `directHorizontalStep == true` (for vertical stacks like Side Drawer):
///   Focus → `◀/▶` steps immediately, `OK` resets to default, `▲/▼` leaves.
/// - `directHorizontalStep == false` (for horizontal rows like Playback HUD):
///   Focus → `◀/▶` navigates the row; press `OK` to enter Adjust Mode where
///   `◀/▶` steps, `▼` resets to default, and `OK`/`BACK`/`▲` exits Adjust Mode.
class TvStepperPill extends StatefulWidget {
  const TvStepperPill({
    super.key,
    required this.label,
    required this.valueText,
    required this.onDecrement,
    required this.onIncrement,
    required this.onReset,
    this.decrementLabel,
    this.incrementLabel,
    this.icon,
    this.isModified = false,
    this.canDecrement = true,
    this.canIncrement = true,
    this.directHorizontalStep = false,
    this.expand = false,
    this.focusNode,
    this.autofocus = false,
    this.onAdjustModeChanged,
    this.onFocusChange,
  });

  final String label;
  final String valueText;
  final String? decrementLabel;
  final String? incrementLabel;
  final IconData? icon;
  final bool isModified;
  final bool canDecrement;
  final bool canIncrement;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;
  final VoidCallback onReset;
  final bool directHorizontalStep;
  final bool expand;
  final FocusNode? focusNode;
  final bool autofocus;
  final ValueChanged<bool>? onAdjustModeChanged;
  final ValueChanged<bool>? onFocusChange;

  @override
  State<TvStepperPill> createState() => _TvStepperPillState();
}

class _TvStepperPillState extends State<TvStepperPill> {
  static const double _focusedBorderWidth = 3.0;
  static const double _unfocusedBorderWidth = 1.5;
  static const double _borderDelta = _focusedBorderWidth - _unfocusedBorderWidth;

  bool _isFocused = false;
  bool _isAdjusting = false;

  void _setAdjusting(bool next) {
    if (_isAdjusting == next) return;
    setState(() => _isAdjusting = next);
    widget.onAdjustModeChanged?.call(next);
  }

  void _handleFocusChange(bool focused) {
    if (_isFocused != focused) {
      setState(() => _isFocused = focused);
    }
    if (!focused && _isAdjusting) {
      _setAdjusting(false);
    }
    if (focused && mounted && Scrollable.maybeOf(context) != null) {
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: tvMotionDuration(
          context,
          const Duration(milliseconds: 140),
          type: TvMotionScaleType.animator,
        ),
        curve: Curves.easeOut,
      );
    }
    widget.onFocusChange?.call(focused);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!mounted) {
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final LogicalKeyboardKey key = event.logicalKey;
    final bool isActivate = key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space;
    final bool isBack =
        key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack;

    if (widget.directHorizontalStep) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (widget.canDecrement) widget.onDecrement();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        if (widget.canIncrement) widget.onIncrement();
        return KeyEventResult.handled;
      }
      if (isActivate && event is KeyDownEvent) {
        widget.onReset();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Horizontal-row mode: browse freely until OK toggles Adjust Mode.
    if (!_isAdjusting) {
      if (isActivate && event is KeyDownEvent) {
        _setAdjusting(true);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.arrowLeft) {
      if (widget.canDecrement) widget.onDecrement();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (widget.canIncrement) widget.onIncrement();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      widget.onReset();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _setAdjusting(false);
      return KeyEventResult.ignored;
    }
    if ((isActivate || isBack) && event is KeyDownEvent) {
      _setAdjusting(false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final bool activeHighlight =
        _isAdjusting || (widget.directHorizontalStep && _isFocused);
    final Color backgroundColor = _isAdjusting
        ? theme.adjustingSurface
        : _isFocused
            ? theme.focusSurface
            : widget.isModified
                ? theme.selectedSurface
                : theme.stageSurfaceElevated;
    final Color borderColor = _isFocused
        ? theme.focusAccent
        : widget.isModified
            ? theme.selectedBorder
            : theme.hudBorder;
    final Color valueColor = activeHighlight || widget.isModified
        ? theme.focusAccent
        : theme.textPrimary;
    final Color labelColor = _isFocused ? theme.textPrimary : theme.textMuted;
    final double extra = _isFocused ? 0.0 : _borderDelta;

    final Widget innerRow = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: widget.expand
          ? MainAxisAlignment.spaceBetween
          : MainAxisAlignment.center,
      children: <Widget>[
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.canDecrement ? widget.onDecrement : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.chevron_left,
                  size: 18,
                  color: widget.canDecrement
                      ? (activeHighlight
                          ? theme.focusAccent
                          : theme.textSecondary)
                      : theme.hudBorderStrong,
                ),
                if (widget.decrementLabel != null)
                  Text(
                    widget.decrementLabel!,
                    style: TextStyle(
                      color: widget.canDecrement
                          ? (activeHighlight
                              ? theme.focusAccent
                              : theme.textMuted)
                          : theme.hudBorderStrong,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (widget.directHorizontalStep || _isAdjusting) {
              widget.onReset();
            } else {
              _setAdjusting(true);
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (widget.icon != null) ...<Widget>[
                  Icon(
                    widget.icon,
                    size: 15,
                    color: activeHighlight || widget.isModified
                        ? theme.focusAccent
                        : theme.textSecondary,
                  ),
                  const SizedBox(width: 5),
                ],
                Text(
                  widget.label,
                  style: TextStyle(
                    color: labelColor,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  widget.valueText,
                  style: TextStyle(
                    color: valueColor,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.canIncrement ? widget.onIncrement : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (widget.incrementLabel != null)
                  Text(
                    widget.incrementLabel!,
                    style: TextStyle(
                      color: widget.canIncrement
                          ? (activeHighlight
                              ? theme.focusAccent
                              : theme.textMuted)
                          : theme.hudBorderStrong,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: widget.canIncrement
                      ? (activeHighlight
                          ? theme.focusAccent
                          : theme.textSecondary)
                      : theme.hudBorderStrong,
                ),
              ],
            ),
          ),
        ),
      ],
    );

    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: _handleFocusChange,
      onKeyEvent: _handleKeyEvent,
      child: AnimatedScale(
        scale: _isAdjusting
            ? 1.06
            : _isFocused
                ? 1.04
                : 1.0,
        duration: tvMotionDuration(
          context,
          const Duration(milliseconds: 110),
        ),
        curve: Curves.easeOut,
        child: AnimatedContainer(
          duration: tvMotionDuration(
            context,
            const Duration(milliseconds: 110),
          ),
          curve: Curves.easeOut,
          padding: EdgeInsets.fromLTRB(
            6 + extra,
            7 + extra,
            6 + extra,
            7 + extra,
          ),
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: borderColor,
              width: _isFocused ? _focusedBorderWidth : _unfocusedBorderWidth,
            ),
          ),
          child: widget.expand
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.center,
                  child: innerRow,
                )
              : innerRow,
        ),
      ),
    );
  }
}
