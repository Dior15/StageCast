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

/// Resolves [duration] to [Duration.zero] when Android TV "Remove animations"
/// is enabled.
Duration tvMotionDuration(BuildContext context, Duration duration) {
  return MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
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
  });

  final bool visible;
  final Widget? child;
  final Duration enterDuration;
  final Duration exitDuration;
  final Curve enterCurve;
  final Curve exitCurve;
  final bool animateOnMount;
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
    final bool disable = MediaQuery.disableAnimationsOf(context);
    _controller.duration = disable ? Duration.zero : widget.enterDuration;
    _controller.reverseDuration = disable ? Duration.zero : widget.exitDuration;

    if (!_didInitialize) {
      _didInitialize = true;
      if (widget.visible && _cachedChild != null) {
        if (disable || !widget.animateOnMount) {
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

    final bool disable = MediaQuery.disableAnimationsOf(context);
    _controller.duration = disable ? Duration.zero : widget.enterDuration;
    _controller.reverseDuration = disable ? Duration.zero : widget.exitDuration;

    final bool shouldShow = widget.visible && widget.child != null;
    final bool wasShowing = oldWidget.visible && oldWidget.child != null;

    if (shouldShow) {
      _cachedChild = widget.child;
      if (!wasShowing ||
          _controller.status == AnimationStatus.reverse ||
          _controller.status == AnimationStatus.dismissed) {
        if (disable) {
          _controller.value = 1.0;
        } else {
          _controller.forward();
        }
      }
    } else {
      if (disable) {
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
  });

  final Object? triggerKey;
  final Widget child;
  final Offset beginOffset;
  final double beginScale;
  final Duration duration;
  final Curve curve;
  final bool animateOnMount;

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
    final bool disable = MediaQuery.disableAnimationsOf(context);
    _controller.duration = disable ? Duration.zero : widget.duration;
    if (!_didInitialize) {
      _didInitialize = true;
      if (widget.animateOnMount) {
        if (disable) {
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
    final bool disable = MediaQuery.disableAnimationsOf(context);
    _controller.duration = disable ? Duration.zero : widget.duration;

    if (oldWidget.triggerKey != widget.triggerKey) {
      if (disable) {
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
