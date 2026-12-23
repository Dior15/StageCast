import 'package:flutter/material.dart';

/// Shared Mali-G31-safe animation durations and curves for StageCast TV.
///
/// All motion primitives rely strictly on GPU transforms (`SlideTransition`,
/// `ScaleTransition`) and alpha-blended `Color` ramps — zero `Opacity`,
/// `AnimatedOpacity`, `FadeTransition`, or `BackdropFilter` layers.
const Duration kTvMotionFast = Duration(milliseconds: 115);
const Duration kTvMotionTab = Duration(milliseconds: 140);
const Duration kTvMotionDialogOpen = Duration(milliseconds: 150);
const Duration kTvMotionStandard = Duration(milliseconds: 190);
const Duration kTvMotionModalEnter = Duration(milliseconds: 210);
const Duration kTvMotionModalExit = Duration(milliseconds: 150);
const Duration kTvMotionVideoVeil = Duration(milliseconds: 220);

const Curve kTvCurveEnter = Curves.easeOutCubic;
const Curve kTvCurveExit = Curves.easeInCubic;

/// Category of Android Developer Options animation scale to apply.
enum TvMotionScaleType { window, transition, animator }

/// Immutable snapshot of Android's three Developer Options animation scales.
///
/// When [fromSystem] is `true`, values reflect the OS `Settings.Global` floats
/// directly (so `transition: 0x` does not accidentally disable `window` or
/// `animator` durations even though Flutter's Android engine flips
/// `MediaQuery.disableAnimations` to `true` when transition scale is `0`).
@immutable
class TvMotionScales {
  const TvMotionScales({
    this.window = 1.0,
    this.transition = 1.0,
    this.animator = 1.0,
    this.fromSystem = false,
  });

  static const TvMotionScales normal = TvMotionScales();
  static const TvMotionScales disabled = TvMotionScales(
    window: 0.0,
    transition: 0.0,
    animator: 0.0,
    fromSystem: true,
  );

  final double window;
  final double transition;
  final double animator;
  final bool fromSystem;

  double scaleFor(TvMotionScaleType type) {
    switch (type) {
      case TvMotionScaleType.window:
        return window;
      case TvMotionScaleType.transition:
        return transition;
      case TvMotionScaleType.animator:
        return animator;
    }
  }

  /// Resolves [base] duration according to the scale for [type].
  Duration resolve(Duration base, TvMotionScaleType type) {
    if (base == Duration.zero) return Duration.zero;
    final double scale = scaleFor(type);
    if (!scale.isFinite || scale <= 0.0) return Duration.zero;
    if (scale == 1.0) return base;
    final int micros = (base.inMicroseconds * scale).round();
    if (micros <= 0) return Duration.zero;
    return Duration(microseconds: micros);
  }

  static String _fmt(double value) {
    if (!value.isFinite) return '1x';
    if (value <= 0.0) return 'Off';
    if (value == value.roundToDouble()) {
      return '${value.toInt()}x';
    }
    final String fixed = value.toStringAsFixed(2);
    final String trimmed = fixed.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return '${trimmed}x';
  }

  /// Compact human-readable readout for Settings diagnostics.
  String formatSummary() {
    if (window <= 0.0 && transition <= 0.0 && animator <= 0.0) {
      return 'Disabled';
    }
    return 'W ${_fmt(window)} · T ${_fmt(transition)} · A ${_fmt(animator)}';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TvMotionScales &&
        other.window == window &&
        other.transition == transition &&
        other.animator == animator &&
        other.fromSystem == fromSystem;
  }

  @override
  int get hashCode => Object.hash(window, transition, animator, fromSystem);
}

/// Propagates [TvMotionScales] down the widget tree so all StageCast motion
/// primitives, dialogs, and scroll animations honor Android Developer Options.
class TvMotionScope extends InheritedWidget {
  const TvMotionScope({
    super.key,
    required this.scales,
    required super.child,
  });

  final TvMotionScales scales;

  static TvMotionScales? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<TvMotionScope>()?.scales;
  }

  static TvMotionScales of(BuildContext context) {
    return maybeOf(context) ?? TvMotionScales.normal;
  }

  @override
  bool updateShouldNotify(TvMotionScope oldWidget) {
    return oldWidget.scales != scales;
  }
}

/// Resolves [duration] using the nearest [TvMotionScope] scale for [type] and
/// falls back to [MediaQuery.disableAnimationsOf] when no system scope is
/// active.
Duration tvMotionDuration(
  BuildContext context,
  Duration duration, {
  TvMotionScaleType type = TvMotionScaleType.animator,
}) {
  final TvMotionScales? scopeScales = TvMotionScope.maybeOf(context);
  final bool mediaDisabled = MediaQuery.disableAnimationsOf(context);
  if (scopeScales != null) {
    if (!scopeScales.fromSystem && mediaDisabled) {
      return Duration.zero;
    }
    return scopeScales.resolve(duration, type);
  }
  return mediaDisabled ? Duration.zero : duration;
}

/// Reusable enter/exit presence wrapper backed by a single
/// [AnimationController].
///
/// - Mounts [child] immediately when [visible] becomes `true` and animates
///   `0.0 -> 1.0`.
/// - When [visible] becomes `false`, immediately wraps the outgoing widget in
///   [IgnorePointer] + [ExcludeFocus] so D-pad focus transfers on frame 1 while
///   the exit transition completes, caches the last non-null child so text and
///   layout never snap blank, and unmounts cleanly on dismissal.
class TvAnimatedPresence extends StatefulWidget {
  const TvAnimatedPresence({
    super.key,
    required this.visible,
    required this.child,
    required this.transitionBuilder,
    this.enterDuration = kTvMotionStandard,
    this.exitDuration = kTvMotionTab,
    this.enterCurve = kTvCurveEnter,
    this.exitCurve = kTvCurveExit,
    this.animateOnMount = true,
    this.scaleType = TvMotionScaleType.transition,
  });

  final bool visible;
  final Widget? child;
  final Duration enterDuration;
  final Duration exitDuration;
  final Curve enterCurve;
  final Curve exitCurve;
  final bool animateOnMount;
  final TvMotionScaleType scaleType;
  final Widget Function(
    BuildContext context,
    Animation<double> animation,
    Widget child,
  ) transitionBuilder;

  @override
  State<TvAnimatedPresence> createState() => _TvAnimatedPresenceState();
}

class _TvAnimatedPresenceState extends State<TvAnimatedPresence>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late CurvedAnimation _curvedAnimation;
  Widget? _cachedChild;
  bool _didInitialize = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.enterDuration,
      reverseDuration: widget.exitDuration,
      value: widget.visible && !widget.animateOnMount ? 1.0 : 0.0,
    );
    _curvedAnimation = CurvedAnimation(
      parent: _controller,
      curve: widget.enterCurve,
      reverseCurve: widget.exitCurve,
    );
    if (widget.visible && widget.child != null) {
      _cachedChild = widget.child;
    }
    _controller.addStatusListener(_handleStatusChange);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Duration enter = tvMotionDuration(
      context,
      widget.enterDuration,
      type: widget.scaleType,
    );
    final Duration exit = tvMotionDuration(
      context,
      widget.exitDuration,
      type: widget.scaleType,
    );
    _controller.duration = enter;
    _controller.reverseDuration = exit;

    if (!_didInitialize) {
      _didInitialize = true;
      if (widget.visible && _cachedChild != null) {
        if (enter == Duration.zero || !widget.animateOnMount) {
          _controller.value = 1.0;
        } else {
          _controller.forward();
        }
      }
    }
  }

  @override
  void didUpdateWidget(covariant TvAnimatedPresence oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enterCurve != widget.enterCurve ||
        oldWidget.exitCurve != widget.exitCurve) {
      _curvedAnimation.dispose();
      _curvedAnimation = CurvedAnimation(
        parent: _controller,
        curve: widget.enterCurve,
        reverseCurve: widget.exitCurve,
      );
    }

    final Duration enter = tvMotionDuration(
      context,
      widget.enterDuration,
      type: widget.scaleType,
    );
    final Duration exit = tvMotionDuration(
      context,
      widget.exitDuration,
      type: widget.scaleType,
    );
    _controller.duration = enter;
    _controller.reverseDuration = exit;

    final bool shouldShow = widget.visible && widget.child != null;
    final bool wasShowing = oldWidget.visible && oldWidget.child != null;

    if (shouldShow) {
      _cachedChild = widget.child;
      if (!wasShowing ||
          _controller.status == AnimationStatus.reverse ||
          _controller.status == AnimationStatus.dismissed) {
        if (enter == Duration.zero) {
          _controller.value = 1.0;
        } else {
          _controller.forward();
        }
      }
    } else {
      if (exit == Duration.zero) {
        _controller.value = 0.0;
        _cachedChild = null;
      } else if (_cachedChild != null &&
          _controller.status != AnimationStatus.dismissed) {
        if (wasShowing || _controller.status == AnimationStatus.forward) {
          _controller.reverse();
        }
      } else {
        _cachedChild = null;
      }
    }
  }

  void _handleStatusChange(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        !(widget.visible && widget.child != null) &&
        mounted) {
      setState(() => _cachedChild = null);
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_handleStatusChange);
    _curvedAnimation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool shouldShow = widget.visible && widget.child != null;
    final Widget? effectiveChild = shouldShow ? widget.child : _cachedChild;

    if (effectiveChild == null ||
        (!shouldShow && _controller.status == AnimationStatus.dismissed)) {
      return const SizedBox.shrink();
    }

    final Widget transitioned = widget.transitionBuilder(
      context,
      _curvedAnimation,
      effectiveChild,
    );

    if (!shouldShow) {
      return IgnorePointer(
        child: ExcludeFocus(child: transitioned),
      );
    }
    return transitioned;
  }
}

/// Edge-to-edge modal entrance/exit using an alpha-blended `ColoredBox` ramp
/// paired with a subtle vertical lift and scale transform (zero `Opacity`).
class TvModalBackdropTransition extends StatelessWidget {
  const TvModalBackdropTransition({
    super.key,
    required this.animation,
    required this.backdropColor,
    required this.child,
    this.beginOffset = const Offset(0.0, 0.05),
    this.beginScale = 0.97,
  });

  final Animation<double> animation;
  final Color backdropColor;
  final Widget child;
  final Offset beginOffset;
  final double beginScale;

  @override
  Widget build(BuildContext context) {
    final Color transparentBackdrop = backdropColor.withAlpha(0);
    final Animation<Offset> slide = Tween<Offset>(
      begin: beginOffset,
      end: Offset.zero,
    ).animate(animation);
    final Animation<double> scale = Tween<double>(
      begin: beginScale,
      end: 1.0,
    ).animate(animation);

    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        AnimatedBuilder(
          animation: animation,
          builder: (BuildContext context, Widget? _) {
            final double t = animation.value.clamp(0.0, 1.0);
            return ColoredBox(
              color: Color.lerp(transparentBackdrop, backdropColor, t)!,
            );
          },
        ),
        SlideTransition(
          position: slide,
          child: ScaleTransition(
            scale: scale,
            child: child,
          ),
        ),
      ],
    );
  }
}

/// Runs a one-shot slide and/or scale transform whenever [triggerKey] changes,
/// keeping a single child element in the tree (never duplicating scrollables).
class TvOneShotSlideScale extends StatefulWidget {
  const TvOneShotSlideScale({
    super.key,
    required this.triggerKey,
    required this.child,
    this.beginOffset = Offset.zero,
    this.beginScale = 1.0,
    this.duration = kTvMotionTab,
    this.curve = kTvCurveEnter,
    this.animateOnMount = false,
    this.scaleType = TvMotionScaleType.transition,
  });

  final Object? triggerKey;
  final Widget child;
  final Offset beginOffset;
  final double beginScale;
  final Duration duration;
  final Curve curve;
  final bool animateOnMount;
  final TvMotionScaleType scaleType;

  @override
  State<TvOneShotSlideScale> createState() => _TvOneShotSlideScaleState();
}

class _TvOneShotSlideScaleState extends State<TvOneShotSlideScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late CurvedAnimation _curvedAnimation;
  bool _didInitialize = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: widget.animateOnMount ? 0.0 : 1.0,
    );
    _curvedAnimation = CurvedAnimation(
      parent: _controller,
      curve: widget.curve,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final Duration resolved = tvMotionDuration(
      context,
      widget.duration,
      type: widget.scaleType,
    );
    _controller.duration = resolved;
    if (!_didInitialize) {
      _didInitialize = true;
      if (widget.animateOnMount) {
        if (resolved == Duration.zero) {
          _controller.value = 1.0;
        } else {
          _controller.forward(from: 0.0);
        }
      }
    }
  }

  @override
  void didUpdateWidget(covariant TvOneShotSlideScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.curve != widget.curve) {
      _curvedAnimation.dispose();
      _curvedAnimation = CurvedAnimation(
        parent: _controller,
        curve: widget.curve,
      );
    }
    final Duration resolved = tvMotionDuration(
      context,
      widget.duration,
      type: widget.scaleType,
    );
    _controller.duration = resolved;

    if (oldWidget.triggerKey != widget.triggerKey) {
      if (resolved == Duration.zero) {
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _curvedAnimation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget current = widget.child;
    if (widget.beginScale != 1.0) {
      current = ScaleTransition(
        scale: Tween<double>(
          begin: widget.beginScale,
          end: 1.0,
        ).animate(_curvedAnimation),
        child: current,
      );
    }
    if (widget.beginOffset != Offset.zero) {
      current = SlideTransition(
        position: Tween<Offset>(
          begin: widget.beginOffset,
          end: Offset.zero,
        ).animate(_curvedAnimation),
        child: current,
      );
    }
    return current;
  }
}
