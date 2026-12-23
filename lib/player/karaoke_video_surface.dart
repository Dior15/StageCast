import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../core/constants.dart';

/// Embeds the native Kotlin SurfaceView + Media3 ExoPlayer PlatformView using
/// Hybrid Composition (`initExpensiveAndroidView`) so hardware video decoders
/// composite directly to the display plane without TextureView overhead.
class KaraokeVideoSurface extends StatelessWidget {
  const KaraokeVideoSurface({
    super.key,
    this.onSurfaceCreated,
  });

  final VoidCallback? onSurfaceCreated;

  @override
  Widget build(BuildContext context) {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(
          child: Text(
            'Native Media3 SurfaceView runs on Android TV',
            style: TextStyle(color: kTextMuted, fontSize: 18),
          ),
        ),
      );
    }

    return ExcludeFocus(
      child: PlatformViewLink(
        viewType: kKaraokeSurfaceViewType,
        surfaceFactory:
            (BuildContext context, PlatformViewController controller) {
          return AndroidViewSurface(
            controller: controller as AndroidViewController,
            gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
            hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          );
        },
        onCreatePlatformView: (PlatformViewCreationParams params) {
          return PlatformViewsService.initExpensiveAndroidView(
            id: params.id,
            viewType: kKaraokeSurfaceViewType,
            layoutDirection: TextDirection.ltr,
            creationParams: const <String, Object?>{},
            creationParamsCodec: const StandardMessageCodec(),
            onFocus: () => params.onFocusChanged(true),
          )
            ..addOnPlatformViewCreatedListener((int id) {
              params.onPlatformViewCreated(id);
              onSurfaceCreated?.call();
            })
            ..create();
        },
      ),
    );
  }
}
