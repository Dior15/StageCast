import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/constants.dart';

enum KaraokePlaybackStatus {
  idle,
  buffering,
  playing,
  paused,
  ended,
  error;

  static KaraokePlaybackStatus fromWire(String? value) {
    switch (value) {
      case 'buffering':
        return KaraokePlaybackStatus.buffering;
      case 'playing':
        return KaraokePlaybackStatus.playing;
      case 'paused':
        return KaraokePlaybackStatus.paused;
      case 'ended':
        return KaraokePlaybackStatus.ended;
      case 'error':
        return KaraokePlaybackStatus.error;
      case 'idle':
      default:
        return KaraokePlaybackStatus.idle;
    }
  }
}

@immutable
class KaraokePlaybackState {
  const KaraokePlaybackState({
    this.status = KaraokePlaybackStatus.idle,
    this.isPlaying = false,
    this.positionMs = 0,
    this.durationMs = 0,
    this.semitones = 0,
    this.pitchMultiplier = 1.0,
    this.tempo = 1.0,
    this.videoWidth = 0,
    this.videoHeight = 0,
    this.isMergedStream = false,
    this.errorMessage,
  });

  final KaraokePlaybackStatus status;
  final bool isPlaying;
  final int positionMs;
  final int durationMs;
  final int semitones;
  final double pitchMultiplier;
  final double tempo;
  final int videoWidth;
  final int videoHeight;
  final bool isMergedStream;
  final String? errorMessage;

  static const KaraokePlaybackState initial = KaraokePlaybackState();

  /// Pitch ratio formula mandated by AGENTS.md: `2^(semitones / 12)`.
  static double pitchForSemitones(int semitones) {
    return math.pow(2.0, semitones / 12.0).toDouble();
  }

  factory KaraokePlaybackState.fromMap(Map<Object?, Object?> map) {
    final int semitones = (map['semitones'] as num?)?.toInt() ?? 0;
    final double pitch = (map['pitchMultiplier'] as num?)?.toDouble() ??
        pitchForSemitones(semitones);
    return KaraokePlaybackState(
      status: KaraokePlaybackStatus.fromWire(map['status'] as String?),
      isPlaying: map['isPlaying'] as bool? ?? false,
      positionMs: (map['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      semitones: semitones,
      pitchMultiplier: pitch,
      tempo: (map['tempo'] as num?)?.toDouble() ?? 1.0,
      videoWidth: (map['videoWidth'] as num?)?.toInt() ?? 0,
      videoHeight: (map['videoHeight'] as num?)?.toInt() ?? 0,
      isMergedStream: map['isMergedStream'] as bool? ?? false,
      errorMessage: map['errorMessage'] as String?,
    );
  }

  KaraokePlaybackState copyWith({
    KaraokePlaybackStatus? status,
    bool? isPlaying,
    int? positionMs,
    int? durationMs,
    int? semitones,
    double? pitchMultiplier,
    double? tempo,
    int? videoWidth,
    int? videoHeight,
    bool? isMergedStream,
    String? errorMessage,
    bool clearError = false,
  }) {
    return KaraokePlaybackState(
      status: status ?? this.status,
      isPlaying: isPlaying ?? this.isPlaying,
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      semitones: semitones ?? this.semitones,
      pitchMultiplier: pitchMultiplier ?? this.pitchMultiplier,
      tempo: tempo ?? this.tempo,
      videoWidth: videoWidth ?? this.videoWidth,
      videoHeight: videoHeight ?? this.videoHeight,
      isMergedStream: isMergedStream ?? this.isMergedStream,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Typed Dart controller wrapping the native Kotlin Media3 ExoPlayer plugin.
class KaraokePlayerController extends ValueNotifier<KaraokePlaybackState> {
  KaraokePlayerController({
    MethodChannel methodChannel = const MethodChannel(kPlayerMethodChannel),
    EventChannel eventChannel = const EventChannel(kPlayerEventChannel),
  })  : _methodChannel = methodChannel,
        _eventChannel = eventChannel,
        super(KaraokePlaybackState.initial);

  final MethodChannel _methodChannel;
  final EventChannel _eventChannel;
  StreamSubscription<dynamic>? _eventSubscription;
  bool _initialized = false;
  bool _disposed = false;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    _initialized = true;

    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      (dynamic event) {
        if (_disposed) return;
        if (event is Map<Object?, Object?>) {
          value = KaraokePlaybackState.fromMap(event);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (_disposed) return;
        debugPrint('Player EventChannel error: $error\n$stackTrace');
        value = value.copyWith(
          status: KaraokePlaybackStatus.error,
          errorMessage: 'Playback connection lost. Please try again.',
        );
      },
    );

    try {
      final dynamic snapshot =
          await _methodChannel.invokeMethod<dynamic>('getState');
      if (!_disposed && snapshot is Map<Object?, Object?>) {
        value = KaraokePlaybackState.fromMap(snapshot);
      }
    } on MissingPluginException {
      // Allows running widget tests / non-Android previews gracefully.
    }
  }

  Future<void> load({
    required String videoUrl,
    String? audioUrl,
    bool autoPlay = true,
    int? semitones,
    double? tempo,
  }) async {
    final int clampedSemitones =
        (semitones ?? value.semitones).clamp(kMinSemitones, kMaxSemitones);
    final double clampedTempo = _clampAndRoundTempo(tempo ?? value.tempo);
    final String? normalizedAudio =
        (audioUrl != null && audioUrl.trim().isNotEmpty)
            ? audioUrl.trim()
            : null;

    await _methodChannel.invokeMethod<void>('load', <String, Object?>{
      'videoUrl': videoUrl.trim(),
      'audioUrl': normalizedAudio,
      'autoPlay': autoPlay,
      'semitones': clampedSemitones,
      'tempo': clampedTempo,
    });
  }

  Future<void> play() async {
    await _methodChannel.invokeMethod<void>('play');
  }

  Future<void> pause() async {
    await _methodChannel.invokeMethod<void>('pause');
  }

  Future<void> togglePlayPause() async {
    if (value.isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> seekTo(int positionMs) async {
    await _methodChannel.invokeMethod<void>(
      'seekTo',
      <String, Object?>{'positionMs': positionMs < 0 ? 0 : positionMs},
    );
  }

  Future<void> seekRelative(int deltaMs) async {
    await _methodChannel.invokeMethod<void>(
      'seekRelative',
      <String, Object?>{'deltaMs': deltaMs},
    );
  }

  Future<void> setPitch(int semitones) async {
    final int clamped = semitones.clamp(kMinSemitones, kMaxSemitones);
    await _methodChannel.invokeMethod<void>(
      'setPitch',
      <String, Object?>{'semitones': clamped},
    );
    if (!_disposed) {
      value = value.copyWith(
        semitones: clamped,
        pitchMultiplier: KaraokePlaybackState.pitchForSemitones(clamped),
      );
    }
  }

  Future<void> stepPitch(int delta) {
    return setPitch(value.semitones + delta);
  }

  Future<void> setTempo(double tempo) async {
    final double clamped = _clampAndRoundTempo(tempo);
    await _methodChannel.invokeMethod<void>(
      'setTempo',
      <String, Object?>{'tempo': clamped},
    );
    if (!_disposed) {
      value = value.copyWith(tempo: clamped);
    }
  }

  Future<void> stepTempo(double delta) {
    return setTempo(value.tempo + delta);
  }

  Future<void> stop() async {
    await _methodChannel.invokeMethod<void>('stop');
  }

  static double _clampAndRoundTempo(double tempo) {
    final double clamped = tempo.clamp(kMinTempo, kMaxTempo);
    return (clamped * 100).round() / 100.0;
  }

  @override
  void dispose() {
    _disposed = true;
    _eventSubscription?.cancel();
    _eventSubscription = null;
    super.dispose();
  }
}
