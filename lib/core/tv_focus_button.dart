import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'constants.dart';

/// D-pad focusable button styled for 10-foot TV viewing.
/// Uses a crisp 3dp cyan focus ring and 1.04x focus scale with zero Opacity
/// or BackdropFilter widgets.
class TvFocusButton extends StatefulWidget {
  const TvFocusButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.compact = false,
    this.padding,
    this.onFocusChange,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selected;
  final bool compact;
  final EdgeInsetsGeometry? padding;
  final ValueChanged<bool>? onFocusChange;

  @override
  State<TvFocusButton> createState() => _TvFocusButtonState();
}

class _TvFocusButtonState extends State<TvFocusButton> {
  bool _isFocused = false;

  void _trigger() {
    widget.onPressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.onPressed != null;
    final Color backgroundColor = _isFocused
        ? kFocusSurface
        : widget.selected
            ? kSelectedSurface
            : kHudSurfaceElevated;
    final Color borderColor = _isFocused
        ? kFocusCyan
        : widget.selected
            ? kSelectedBorder
            : kHudBorder;
    final Color foregroundColor = enabled
        ? (_isFocused ? kFocusCyan : kTextPrimary)
        : kTextMuted;

    final EdgeInsetsGeometry effectivePadding = widget.padding ??
        EdgeInsets.symmetric(
          horizontal: widget.compact ? 14 : 18,
          vertical: widget.compact ? 10 : 12,
        );

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (focused) {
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
            padding: effectivePadding,
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: borderColor,
                width: _isFocused ? 3.0 : 1.5,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (widget.icon != null) ...<Widget>[
                  Icon(
                    widget.icon,
                    size: widget.compact ? 18 : 20,
                    color: foregroundColor,
                  ),
                  const SizedBox(width: 8),
                ],
                Text(
                  widget.label,
                  style: TextStyle(
                    color: foregroundColor,
                    fontSize: widget.compact ? 14 : 15,
                    fontWeight: _isFocused || widget.selected
                        ? FontWeight.w700
                        : FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
