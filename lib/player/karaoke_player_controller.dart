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

/// Event emitted by the native RMS silence monitor during the final 20% of a track.
@immutable
class SilenceDetectedEvent {
  const SilenceDetectedEvent({
    required this.dbfs,
    required this.silentDurationMs,
    required this.positionMs,
    required this.durationMs,
  });

  final double dbfs;
  final int silentDurationMs;
  final int positionMs;
  final int durationMs;

  factory SilenceDetectedEvent.fromMap(Map<Object?, Object?> map) {
    return SilenceDetectedEvent(
      dbfs: (map['dbfs'] as num?)?.toDouble() ?? -120.0,
      silentDurationMs: (map['silentDurationMs'] as num?)?.toInt() ?? 0,
      positionMs: (map['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
    );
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
    this.vocalCutEnabled = false,
    this.vocalVolume = kDefaultVocalCutVolume,
    this.vocalBandGamma = kDefaultVocalBandGamma,
    this.lyricsActive = false,
    this.avSyncOffsetMs = 0,
    this.errorMessage,
    this.errorCode,
    this.isRecoverableError = false,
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
  final bool vocalCutEnabled;
  final double vocalVolume;
  final double vocalBandGamma;
  final bool lyricsActive;
  final int avSyncOffsetMs;
  final String? errorMessage;
  final int? errorCode;
  final bool isRecoverableError;

  static const KaraokePlaybackState initial = KaraokePlaybackState();

  /// Returns true when every field except [positionMs] matches [other].
  /// Used to suppress full-screen Riverpod rebuilds on high-frequency position ticks.
  bool sameExceptPosition(KaraokePlaybackState other) {
    return status == other.status &&
        isPlaying == other.isPlaying &&
        durationMs == other.durationMs &&
        semitones == other.semitones &&
        pitchMultiplier == other.pitchMultiplier &&
        tempo == other.tempo &&
        videoWidth == other.videoWidth &&
        videoHeight == other.videoHeight &&
        isMergedStream == other.isMergedStream &&
        vocalCutEnabled == other.vocalCutEnabled &&
        vocalVolume == other.vocalVolume &&
        vocalBandGamma == other.vocalBandGamma &&
        lyricsActive == other.lyricsActive &&
        avSyncOffsetMs == other.avSyncOffsetMs &&
        errorMessage == other.errorMessage &&
        errorCode == other.errorCode &&
        isRecoverableError == other.isRecoverableError;
  }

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
      vocalCutEnabled: map['vocalCut'] as bool? ?? false,
      vocalVolume: ((map['vocalVolume'] as num?)?.toDouble() ??
              kDefaultVocalCutVolume)
          .clamp(kMinVocalVolume, kMaxVocalVolume),
      vocalBandGamma: ((map['vocalBandGamma'] as num?)?.toDouble() ??
              kDefaultVocalBandGamma)
          .clamp(kMinVocalBandGamma, kMaxVocalBandGamma),
      lyricsActive: map['lyricsActive'] as bool? ?? false,
      avSyncOffsetMs: ((map['avSyncOffsetMs'] as num?)?.toInt() ?? 0)
          .clamp(kMinAvSyncOffsetMs, kMaxAvSyncOffsetMs),
      errorMessage: map['errorMessage'] as String?,
      errorCode: (map['errorCode'] as num?)?.toInt(),
      isRecoverableError: map['isRecoverableError'] as bool? ?? false,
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
    bool? vocalCutEnabled,
    double? vocalVolume,
    double? vocalBandGamma,
    bool? lyricsActive,
    int? avSyncOffsetMs,
    String? errorMessage,
    int? errorCode,
    bool? isRecoverableError,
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
      vocalCutEnabled: vocalCutEnabled ?? this.vocalCutEnabled,
      vocalVolume: vocalVolume ?? this.vocalVolume,
      vocalBandGamma: vocalBandGamma ?? this.vocalBandGamma,
      lyricsActive: lyricsActive ?? this.lyricsActive,
      avSyncOffsetMs: avSyncOffsetMs ?? this.avSyncOffsetMs,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      errorCode: clearError ? null : (errorCode ?? this.errorCode),
      isRecoverableError:
          clearError ? false : (isRecoverableError ?? this.isRecoverableError),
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
  final StreamController<SilenceDetectedEvent> _silenceController =
      StreamController<SilenceDetectedEvent>.broadcast();
  StreamSubscription<dynamic>? _eventSubscription;
  bool _initialized = false;
  bool _disposed = false;

  /// Broadcast stream emitting smart outro silence detections from native PCM tap.
  Stream<SilenceDetectedEvent> get onSilenceDetected =>
      _silenceController.stream;

  Future<void> initialize() async {
    if (_initialized || _disposed) return;
    _initialized = true;

    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      (dynamic event) {
        if (_disposed) return;
        if (event is Map<Object?, Object?>) {
          if (event['event'] == 'onSilenceDetected') {
            _silenceController.add(SilenceDetectedEvent.fromMap(event));
            return;
          }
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
    bool? vocalCut,
    double? vocalVolume,
    bool? lyricsActive,
    int startPositionMs = 0,
  }) async {
    final int clampedSemitones =
        (semitones ?? value.semitones).clamp(kMinSemitones, kMaxSemitones);
    final double clampedTempo = _clampAndRoundTempo(tempo ?? value.tempo);
    final bool resolvedVocalCut = vocalCut ?? value.vocalCutEnabled;
    final double resolvedVocalVolume =
        _clampAndRoundVocalVolume(vocalVolume ?? value.vocalVolume);
    final bool resolvedLyricsActive = lyricsActive ?? value.lyricsActive;
    final String? normalizedAudio =
        (audioUrl != null && audioUrl.trim().isNotEmpty)
            ? audioUrl.trim()
            : null;

    final Map<String, Object?> args = <String, Object?>{
      'videoUrl': videoUrl.trim(),
      'audioUrl': normalizedAudio,
      'autoPlay': autoPlay,
      'semitones': clampedSemitones,
      'tempo': clampedTempo,
      'vocalCut': resolvedVocalCut,
      'vocalVolume': resolvedVocalVolume,
      'lyricsActive': resolvedLyricsActive,
    };
    if (startPositionMs > 0) {
      args['startPositionMs'] = startPositionMs;
    }

    await _methodChannel.invokeMethod<void>('load', args);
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

  Future<void> setVocalCut(bool enabled) async {
    await _methodChannel.invokeMethod<void>(
      'setVocalCut',
      <String, Object?>{'enabled': enabled},
    );
    if (!_disposed) {
      value = value.copyWith(vocalCutEnabled: enabled);
    }
  }

  Future<void> setVocalVolume(double volume) async {
    final double clamped = _clampAndRoundVocalVolume(volume);
    await _methodChannel.invokeMethod<void>(
      'setVocalVolume',
      <String, Object?>{'volume': clamped},
    );
    if (!_disposed) {
      value = value.copyWith(vocalVolume: clamped);
    }
  }

  Future<void> stepVocalVolume(double delta) {
    return setVocalVolume(value.vocalVolume + delta);
  }

  Future<void> setVocalBandGamma(double gamma) async {
    final double clamped = _clampAndRoundVocalBandGamma(gamma);
    await _methodChannel.invokeMethod<void>(
      'setVocalBandGamma',
      <String, Object?>{'gamma': clamped},
    );
    if (!_disposed) {
      value = value.copyWith(vocalBandGamma: clamped);
    }
  }

  Future<void> setVocalBassKeepHz(int hz) async {
    final int clamped = hz.clamp(80, 220);
    await _methodChannel.invokeMethod<void>(
      'setVocalBassKeepHz',
      <String, Object?>{'hz': clamped},
    );
  }

  Future<void> setSoundboardVolume(double volume) async {
    final double clamped = volume.clamp(0.0, 1.0);
    await _methodChannel.invokeMethod<void>(
      'setSoundboardVolume',
      <String, Object?>{'volume': clamped},
    );
  }

  Future<void> setVideoResizeMode(String mode) async {
    final String normalized = mode.trim().toLowerCase() == 'fill' ? 'fill' : 'fit';
    await _methodChannel.invokeMethod<void>(
      'setVideoResizeMode',
      <String, Object?>{'mode': normalized},
    );
  }

  Future<void> setSilenceMonitorConfig({
    required double thresholdDbfs,
    required int requiredWindows,
  }) async {
    await _methodChannel.invokeMethod<void>(
      'setSilenceMonitorConfig',
      <String, Object?>{
        'thresholdDbfs': thresholdDbfs.clamp(-65.0, -25.0),
        'requiredWindows': requiredWindows.clamp(4, 40),
      },
    );
  }

  Future<void> setLyricsActive(bool enabled) async {
    await _methodChannel.invokeMethod<void>(
      'setLyricsActive',
      <String, Object?>{'enabled': enabled},
    );
    if (!_disposed) {
      value = value.copyWith(lyricsActive: enabled);
    }
  }

  Future<void> setAvSyncOffset(int offsetMs) async {
    final int clamped =
        offsetMs.clamp(kMinAvSyncOffsetMs, kMaxAvSyncOffsetMs);
    await _methodChannel.invokeMethod<void>(
      'setAvSyncOffset',
      <String, Object?>{'offsetMs': clamped},
    );
    if (!_disposed) {
      value = value.copyWith(avSyncOffsetMs: clamped);
    }
  }

  Future<void> stepAvSyncOffset(int deltaMs) {
    return setAvSyncOffset(value.avSyncOffsetMs + deltaMs);
  }

  Future<bool> playSfx(String sfxId) async {
    final String normalized = sfxId.trim().toLowerCase();
    if (!kAllowedSfxIds.contains(normalized)) return false;
    try {
      final bool? played = await _methodChannel.invokeMethod<bool>(
        'playSfx',
        <String, Object?>{'sfxId': normalized},
      );
      return played ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> stop() async {
    await _methodChannel.invokeMethod<void>('stop');
  }

  static double _clampAndRoundTempo(double tempo) {
    final double clamped = tempo.clamp(kMinTempo, kMaxTempo);
    return (clamped * 100).round() / 100.0;
  }

  static double _clampAndRoundVocalVolume(double volume) {
    final double clamped = volume.clamp(kMinVocalVolume, kMaxVocalVolume);
    return (clamped * 100).round() / 100.0;
  }

  static double _clampAndRoundVocalBandGamma(double gamma) {
    if (gamma.isNaN || gamma.isInfinite) return kDefaultVocalBandGamma;
    final double clamped =
        gamma.clamp(kMinVocalBandGamma, kMaxVocalBandGamma);
    final double rounded = (clamped * 10).round() / 10.0;
    return rounded.clamp(kMinVocalBandGamma, kMaxVocalBandGamma);
  }

  @override
  void dispose() {
    _disposed = true;
    _eventSubscription?.cancel();
    _eventSubscription = null;
    unawaited(_silenceController.close());
    super.dispose();
  }
}
