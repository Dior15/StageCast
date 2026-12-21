import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'constants.dart';

/// Generic 10-foot D-pad focusable card with a 3dp `#00E5FF` focus ring and
/// 1.04x focus scale transform. Uses solid/alpha-blended containers only.
class TvFocusCard extends StatefulWidget {
  const TvFocusCard({
    super.key,
    required this.child,
    required this.onPressed,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.padding = EdgeInsets.zero,
    this.borderRadius = 12.0,
    this.backgroundColor,
    this.focusedBackgroundColor,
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
  final ValueChanged<bool>? onFocusChange;

  @override
  State<TvFocusCard> createState() => _TvFocusCardState();
}

class _TvFocusCardState extends State<TvFocusCard> {
  bool _isFocused = false;

  void _trigger() {
    widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onPressed != null;
    final Color bg = _isFocused
        ? (widget.focusedBackgroundColor ?? kFocusSurface)
        : widget.selected
            ? kSelectedSurface
            : (widget.backgroundColor ?? kHudSurfaceElevated);
    final Color borderColor = _isFocused
        ? kFocusCyan
        : widget.selected
            ? kSelectedBorder
            : kHudBorder;

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (bool focused) {
        if (_isFocused != focused) {
          setState(() => _isFocused = focused);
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
            padding: widget.padding,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border: Border.all(
                color: borderColor,
                width: _isFocused ? 3.0 : 1.5,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                (widget.borderRadius - (_isFocused ? 2.5 : 1.0)).clamp(0.0, 999),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
