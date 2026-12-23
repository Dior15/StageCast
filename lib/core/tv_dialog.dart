import 'package:flutter/material.dart';

import 'tv_motion.dart';

/// Custom popup route for 10-foot TV dialogs using pure GPU scale/slide
/// transitions and `PopupRoute`'s native color-animated barrier — zero
/// `Opacity` or `FadeTransition` layers over live video.
class _TvDialogRoute<T> extends PopupRoute<T> {
  _TvDialogRoute({
    required this.pageBuilder,
    required this.barrierColor,
    required this.barrierDismissible,
    required this.barrierLabel,
    required Duration enterDuration,
    required Duration exitDuration,
  })  : _enterDuration = enterDuration,
        _reverseDuration = exitDuration;

  final RoutePageBuilder pageBuilder;

  @override
  final Color? barrierColor;

  @override
  final bool barrierDismissible;

  @override
  final String? barrierLabel;

  final Duration _enterDuration;
  Duration _reverseDuration;
  CurvedAnimation? _curvedAnimation;

  void setInstantReverse() {
    _reverseDuration = Duration.zero;
  }

  CurvedAnimation _resolveCurved(Animation<double> animation) {
    if (_curvedAnimation?.parent != animation) {
      _curvedAnimation?.dispose();
      _curvedAnimation = CurvedAnimation(
        parent: animation,
        curve: kTvCurveEnter,
        reverseCurve: kTvCurveExit,
      );
    }
    return _curvedAnimation!;
  }

  @override
  void dispose() {
    _curvedAnimation?.dispose();
    _curvedAnimation = null;
    super.dispose();
  }

  @override
  Duration get transitionDuration => _enterDuration;

  @override
  Duration get reverseTransitionDuration => _reverseDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return pageBuilder(context, animation, secondaryAnimation);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final CurvedAnimation curved = _resolveCurved(animation);
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0.0, 0.03),
        end: Offset.zero,
      ).animate(curved),
      child: ScaleTransition(
        scale: Tween<double>(
          begin: 0.93,
          end: 1.0,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

/// Displays a modal TV dialog with snappy scale + lift enter (`150ms`) and
/// crisp scale-down exit (`115ms`), with zero `Opacity` or `FadeTransition`.
Future<T?> showTvDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color barrierColor = const Color(0xBD000000),
  bool barrierDismissible = true,
}) {
  return Navigator.of(context).push<T>(
    _TvDialogRoute<T>(
      barrierDismissible: barrierDismissible,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: barrierColor,
      enterDuration: tvMotionDuration(
        context,
        kTvMotionDialogOpen,
        type: TvMotionScaleType.window,
      ),
      exitDuration: tvMotionDuration(
        context,
        kTvMotionFast,
        type: TvMotionScaleType.window,
      ),
      pageBuilder: (
        BuildContext dialogContext,
        Animation<double> animation,
        Animation<double> secondaryAnimation,
      ) =>
          builder(dialogContext),
    ),
  );
}

/// Backwards-compatible alias for [showTvDialog].
Future<T?> showInstantTvDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color barrierColor = const Color(0xBD000000),
  bool barrierDismissible = true,
}) {
  return showTvDialog<T>(
    context: context,
    builder: builder,
    barrierColor: barrierColor,
    barrierDismissible: barrierDismissible,
  );
}

/// Pops a TV dialog immediately with `Duration.zero` reverse transition so
/// launching `Play Now` never leaves a lingering ghost over `KaraokeVideoSurface`.
void popTvDialogInstant<T>(BuildContext context, [T? result]) {
  final ModalRoute<dynamic>? route = ModalRoute.of(context);
  if (route is _TvDialogRoute<dynamic>) {
    route.setInstantReverse();
  }
  Navigator.of(context).pop<T>(result);
}
