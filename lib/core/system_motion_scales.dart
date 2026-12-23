import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tv_motion.dart';

const String kSystemMotionMethodChannel = 'com.stagecast.tv/system_motion';
const String kSystemMotionEventChannel = 'com.stagecast.tv/system_motion_events';

double _sanitizeScaleValue(Object? raw) {
  if (raw is! num) return 1.0;
  final double value = raw.toDouble();
  if (!value.isFinite) return 1.0;
  return value < 0.0 ? 0.0 : value;
}

/// Parses a native channel payload into a [TvMotionScales] snapshot.
TvMotionScales parseSystemMotionScales(Object? raw) {
  if (raw is! Map<Object?, Object?>) {
    return TvMotionScales.normal;
  }
  return TvMotionScales(
    window: _sanitizeScaleValue(raw['window']),
    transition: _sanitizeScaleValue(raw['transition']),
    animator: _sanitizeScaleValue(raw['animator']),
    fromSystem: true,
  );
}

final systemMotionScalesProvider =
    NotifierProvider<SystemMotionScalesController, TvMotionScales>(
  SystemMotionScalesController.new,
);

/// Bridges Android Developer Options animation scales (`window`, `transition`,
/// `animator`) from [SystemMotionPlugin] into Riverpod state.
class SystemMotionScalesController extends Notifier<TvMotionScales> {
  SystemMotionScalesController({
    MethodChannel? methodChannel,
    EventChannel? eventChannel,
    bool? isAndroidOverride,
  })  : _methodChannel =
            methodChannel ?? const MethodChannel(kSystemMotionMethodChannel),
        _eventChannel =
            eventChannel ?? const EventChannel(kSystemMotionEventChannel),
        _isAndroidOverride = isAndroidOverride;

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  final bool? _isAndroidOverride;

  StreamSubscription<Object?>? _subscription;
  bool _disposed = false;
  bool _initialized = false;

  bool get _isAndroid =>
      _isAndroidOverride ?? (defaultTargetPlatform == TargetPlatform.android);

  @override
  TvMotionScales build() {
    _disposed = false;
    _initialized = false;
    ref.onDispose(_dispose);
    return TvMotionScales.normal;
  }

  /// Subscribes to live scale change events and fetches the current snapshot.
  Future<void> initialize() async {
    if (!_isAndroid || _disposed || _initialized) return;
    _initialized = true;
    try {
      _subscription = _eventChannel.receiveBroadcastStream().listen(
        (Object? event) {
          if (_disposed || event is! Map<Object?, Object?>) return;
          final TvMotionScales next = parseSystemMotionScales(event);
          if (state != next) {
            state = next;
          }
        },
        onError: (_) {
          // Keep current/default scales if the native stream errors.
        },
      );
    } on MissingPluginException {
      // Safe fallback in headless tests / non-Android hosts.
    } on PlatformException {
      // Safe fallback if native observer registration fails.
    }
    await refresh();
  }

  /// Pulls the latest animation scales from Android `Settings.Global`.
  Future<void> refresh() async {
    if (!_isAndroid || _disposed) return;
    try {
      final Object? raw =
          await _methodChannel.invokeMethod<Object?>('getAnimationScales');
      if (_disposed || raw is! Map<Object?, Object?>) return;
      final TvMotionScales next = parseSystemMotionScales(raw);
      if (state != next) {
        state = next;
      }
    } on MissingPluginException {
      // Safe fallback in headless tests / non-Android hosts.
    } on PlatformException {
      // Safe fallback if reading Settings.Global fails.
    }
  }

  void _dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    _subscription = null;
  }
}
