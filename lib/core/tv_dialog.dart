import 'package:flutter/material.dart';

/// Displays a modal TV dialog with zero enter/exit transition so it never
/// introduces an `Opacity` / `FadeTransition` layer over live video or leaves
/// a fading ghost when dismissed right before mounting `KaraokeVideoSurface`.
Future<T?> showInstantTvDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color barrierColor = const Color(0xBD000000),
  bool barrierDismissible = true,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: barrierColor,
    transitionDuration: Duration.zero,
    transitionBuilder: (
      BuildContext context,
      Animation<double> animation,
      Animation<double> secondaryAnimation,
      Widget child,
    ) =>
        child,
    pageBuilder: (
      BuildContext dialogContext,
      Animation<double> animation,
      Animation<double> secondaryAnimation,
    ) =>
        builder(dialogContext),
  );
}
