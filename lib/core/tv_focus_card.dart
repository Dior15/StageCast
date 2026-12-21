import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'stage_theme.dart';

/// Generic 10-foot D-pad focusable card with a 3dp `#00E5FF` focus ring,
/// 1.04x focus scale transform, and border-width padding compensation so inner
/// layout never shifts on focus. Uses solid/alpha-blended containers only.
class TvFocusCard extends StatefulWidget {
  const TvFocusCard({
    super.key,
    required this.child,
    required this.onPressed,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.padding = EdgeInsets.zero,
    this.borderRadius = 14.0,
    this.backgroundColor,
    this.focusedBackgroundColor,
    this.accentColor,
    this.onFocusChange,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selected;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color? backgroundColor;
  final Color? focusedBackgroundColor;
  final Color? accentColor;
  final ValueChanged<bool>? onFocusChange;

  @override
  State<TvFocusCard> createState() => _TvFocusCardState();
}

class _TvFocusCardState extends State<TvFocusCard> {
  static const double _focusedBorderWidth = 3.0;
  static const double _unfocusedBorderWidth = 1.5;
  static const double _borderDelta = _focusedBorderWidth - _unfocusedBorderWidth;

  bool _isFocused = false;

  void _trigger() {
    widget.onPressed?.call();
  }

  EdgeInsetsGeometry _resolvePadding(bool focused) {
    final EdgeInsets resolved =
        widget.padding.resolve(Directionality.of(context));
    final double extra = focused ? 0.0 : _borderDelta;
    return EdgeInsets.fromLTRB(
      resolved.left + extra,
      resolved.top + extra,
      resolved.right + extra,
      resolved.bottom + extra,
    );
  }

  void _ensureVisible() {
    if (!mounted) return;
    if (Scrollable.maybeOf(context) != null) {
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final bool enabled = widget.onPressed != null;
    final Color bg = _isFocused
        ? (widget.focusedBackgroundColor ?? theme.focusSurface)
        : widget.selected
            ? theme.selectedSurface
            : (widget.backgroundColor ?? theme.stageSurfaceElevated);
    final Color borderColor = _isFocused
        ? theme.focusAccent
        : widget.selected
            ? (widget.accentColor ?? theme.selectedBorder)
            : theme.hudBorder;

    Widget content = widget.child;
    if (widget.accentColor != null) {
      content = Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          content,
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              height: 3.0,
              color: widget.accentColor,
            ),
          ),
        ],
      );
    }

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (bool focused) {
        if (_isFocused != focused) {
          setState(() => _isFocused = focused);
        }
        if (focused) {
          _ensureVisible();
        }
        widget.onFocusChange?.call(focused);
      },
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
            ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
            ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false):
            ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
            ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            if (enabled) {
              _trigger();
            }
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: enabled ? _trigger : null,
        child: AnimatedScale(
          scale: _isFocused ? 1.04 : 1.0,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: Container(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border: Border.all(
                color: borderColor,
                width: _isFocused
                    ? _focusedBorderWidth
                    : _unfocusedBorderWidth,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                (widget.borderRadius -
                        (_isFocused
                            ? _focusedBorderWidth
                            : _unfocusedBorderWidth))
                    .clamp(0.0, 999.0),
              ),
              child: Padding(
                padding: _resolvePadding(_isFocused),
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
