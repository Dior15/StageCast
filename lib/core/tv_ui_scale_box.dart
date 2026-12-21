import 'package:flutter/material.dart';

import 'constants.dart';

/// Returns overscan padding in logical coordinates that guarantees at least
/// `48x27dp` physical safe margin at any [uiScale].
EdgeInsets tvOverscanPadding(double uiScale) {
  final double factor = uiScale > 0 && uiScale < 1.0 ? 1.0 / uiScale : 1.0;
  return EdgeInsets.symmetric(
    horizontal: kOverscanHorizontal * factor,
    vertical: kOverscanVertical * factor,
  );
}

/// Matrix-only UI scaling wrapper for Flutter TV overlays.
///
/// MUST never wrap `KaraokeVideoSurface` (`SurfaceView` PlatformView) so the
/// hardware video decoder composites directly at native 1:1 resolution.
/// Uses zero `Opacity`, `BackdropFilter`, or offscreen `saveLayer`.
class TvUiScaleBox extends StatelessWidget {
  const TvUiScaleBox({
    super.key,
    required this.scale,
    required this.child,
  });

  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if ((scale - 1.0).abs() < 0.001) {
      return child;
    }

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double safeScale = scale.clamp(0.5, 2.0);
        final double logicalWidth = constraints.maxWidth / safeScale;
        final double logicalHeight = constraints.maxHeight / safeScale;
        final MediaQueryData mediaQuery = MediaQuery.of(context);

        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: logicalWidth,
            maxWidth: logicalWidth,
            minHeight: logicalHeight,
            maxHeight: logicalHeight,
            child: Transform.scale(
              scale: safeScale,
              alignment: Alignment.topLeft,
              child: MediaQuery(
                data: mediaQuery.copyWith(
                  size: Size(logicalWidth, logicalHeight),
                ),
                child: SizedBox(
                  width: logicalWidth,
                  height: logicalHeight,
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
