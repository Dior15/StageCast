import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'stage_theme.dart';
import 'tv_motion.dart';

/// Visual hierarchy variants for 10-foot TV focusable buttons.
enum TvButtonVariant { primary, secondary, subtle, danger }

/// D-pad focusable button styled for 10-foot TV viewing.
/// Uses a crisp 3dp cyan focus ring, 1.04x focus scale, and border-width
/// padding compensation so text never shifts on focus. Zero Opacity or
/// BackdropFilter widgets.
class TvFocusButton extends StatefulWidget {
  const TvFocusButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.subtitle,
    this.variant = TvButtonVariant.secondary,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.compact = false,
    this.expand = false,
    this.minHeight,
    this.padding,
    this.onFocusChange,
    this.accentColor,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final String? subtitle;
  final TvButtonVariant variant;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selected;
  final bool compact;
  final bool expand;
  final double? minHeight;
  final EdgeInsetsGeometry? padding;
  final ValueChanged<bool>? onFocusChange;
  final Color? accentColor;
  final String? semanticLabel;

  @override
  State<TvFocusButton> createState() => _TvFocusButtonState();
}

class _TvFocusButtonState extends State<TvFocusButton> {
  static const double _focusedBorderWidth = 3.0;
  static const double _unfocusedBorderWidth = 1.5;
  static const double _borderDelta = _focusedBorderWidth - _unfocusedBorderWidth;

  bool _isFocused = false;

  void _trigger() {
    widget.onPressed?.call();
  }

  EdgeInsetsGeometry _resolvePadding(bool focused) {
    final EdgeInsetsGeometry base = widget.padding ??
        EdgeInsets.symmetric(
          horizontal: widget.compact ? 14 : 18,
          vertical: widget.compact ? 9 : 12,
        );
    final EdgeInsets resolved = base.resolve(Directionality.of(context));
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
        duration: tvMotionDuration(
          context,
          const Duration(milliseconds: 140),
          type: TvMotionScaleType.animator,
        ),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final StageTheme theme = StageTheme.of(context);
    final bool enabled = widget.onPressed != null;
    final Color? accent = widget.accentColor;

    final Color backgroundColor;
    final Color borderColor;
    final Color foregroundColor;

    switch (widget.variant) {
      case TvButtonVariant.primary:
        if (_isFocused && enabled) {
          backgroundColor = theme.focusAccent;
          borderColor = theme.focusAccent;
          foregroundColor = theme.onFocusAccent;
        } else if (widget.selected && enabled) {
          backgroundColor = theme.focusSurface;
          borderColor = theme.focusAccent;
          foregroundColor = theme.focusAccent;
        } else {
          backgroundColor =
              enabled ? theme.focusSurface : theme.stageSurface;
          borderColor = enabled ? theme.selectedBorder : theme.hudBorder;
          foregroundColor = enabled ? theme.focusAccent : theme.textMuted;
        }
      case TvButtonVariant.subtle:
        backgroundColor = _isFocused
            ? theme.focusSurface
            : widget.selected
                ? theme.selectedSurface
                : theme.subtleButtonSurface;
        borderColor = _isFocused
            ? theme.focusAccent
            : widget.selected
                ? (accent ?? theme.selectedBorder)
                : theme.hudBorder;
        foregroundColor = enabled
            ? (_isFocused
                ? theme.focusAccent
                : widget.selected
                    ? (accent ?? theme.textPrimary)
                    : theme.textSecondary)
            : theme.textMuted;
      case TvButtonVariant.danger:
        backgroundColor = _isFocused
            ? theme.dangerFocusedSurface
            : theme.dangerSurface;
        borderColor = _isFocused ? theme.focusAccent : theme.dangerBorder;
        foregroundColor = enabled ? theme.statusRed : theme.textMuted;
      case TvButtonVariant.secondary:
        backgroundColor = _isFocused
            ? theme.focusSurface
            : widget.selected
                ? (accent != null
                    ? Color.alphaBlend(
                        accent.withAlpha(32),
                        theme.stageSurfaceElevated,
                      )
                    : theme.selectedSurface)
                : theme.stageSurfaceElevated;
        borderColor = _isFocused
            ? theme.focusAccent
            : widget.selected
                ? (accent ?? theme.selectedBorder)
                : theme.hudBorder;
        foregroundColor = enabled
            ? (_isFocused
                ? theme.focusAccent
                : widget.selected
                    ? (accent ?? theme.textPrimary)
                    : theme.textPrimary)
            : theme.textMuted;
    }

    final Color iconColor =
        _isFocused && widget.variant == TvButtonVariant.primary
            ? theme.onFocusAccent
            : (enabled && accent != null && !_isFocused
                ? accent
                : foregroundColor);

    final Widget textContent = widget.subtitle == null
        ? Text(
            widget.label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: foregroundColor,
              fontSize: widget.compact ? 13.5 : 15,
              fontWeight: _isFocused ||
                      widget.selected ||
                      widget.variant == TvButtonVariant.primary
                  ? FontWeight.w700
                  : FontWeight.w600,
              letterSpacing: 0.15,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: foregroundColor,
                  fontSize: widget.compact ? 13.5 : 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.15,
                ),
              ),
              Text(
                widget.subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _isFocused && widget.variant == TvButtonVariant.primary
                      ? theme.onFocusAccent.withAlpha(204)
                      : theme.textMuted,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          );

    final bool hasLabel = widget.label.isNotEmpty || widget.subtitle != null;
    final Widget rowContent = !hasLabel && widget.icon != null
        ? Icon(
            widget.icon,
            size: widget.compact ? 18 : 20,
            color: iconColor,
          )
        : Row(
            mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: widget.subtitle != null
                ? MainAxisAlignment.start
                : MainAxisAlignment.center,
            children: <Widget>[
              if (widget.icon != null) ...<Widget>[
                Icon(
                  widget.icon,
                  size: widget.compact ? 18 : 20,
                  color: iconColor,
                ),
                const SizedBox(width: 8),
              ],
              if (widget.expand)
                Expanded(child: textContent)
              else
                Flexible(child: textContent),
            ],
          );

    final Widget button = FocusableActionDetector(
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
            constraints: widget.minHeight != null
                ? BoxConstraints(minHeight: widget.minHeight!)
                : null,
            padding: _resolvePadding(_isFocused),
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: borderColor,
                width: _isFocused
                    ? _focusedBorderWidth
                    : _unfocusedBorderWidth,
              ),
            ),
            child: rowContent,
          ),
        ),
      ),
    );
    if (widget.semanticLabel != null) {
      return Semantics(
        label: widget.semanticLabel,
        button: true,
        enabled: enabled,
        child: button,
      );
    }
    return button;
  }
}
