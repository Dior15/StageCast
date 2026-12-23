import 'package:flutter/foundation.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';

const List<double> kUiScalePresets = <double>[0.85, 0.90, 1.0, 1.10, 1.20];
const List<double> kLyricsScalePresets = <double>[0.85, 1.0, 1.15, 1.30];
const List<int> kHudAutoHideOptions = <int>[3, 5, 8, 12, 0];
const List<int> kRemoteServerPortOptions = <int>[8080, 8081, 8888, 9000];

/// Highlight style used by `LyricsOverlay` during active playback.
enum LyricsHighlightMode {
  sweep(key: 'sweep', label: 'Karaoke Sweep'),
  word(key: 'word', label: 'Word Highlight'),
  line(key: 'line', label: 'Line Only');

  const LyricsHighlightMode({
    required this.key,
    required this.label,
  });

  final String key;
  final String label;

  static LyricsHighlightMode fromKey(String? raw) {
    final String normalized = raw?.trim().toLowerCase() ?? '';
    for (final LyricsHighlightMode mode in LyricsHighlightMode.values) {
      if (mode.key == normalized || mode.name.toLowerCase() == normalized) {
        return mode;
      }
    }
    return LyricsHighlightMode.sweep;
  }
}

/// Formats a UI or lyrics scale factor as a percentage (e.g. `100%`).
String formatScalePercent(double scale) => '${(scale * 100).round()}%';

/// Formats a HUD auto-hide timeout option (`0` = `Never`).
String formatHudAutoHide(int seconds) => seconds <= 0 ? 'Never' : '${seconds}s';

double _snapToNearestDouble(double value, List<double> presets, double fallback) {
  if (presets.isEmpty || value.isNaN || value.isInfinite) return fallback;
  double best = presets.first;
  double bestDiff = (best - value).abs();
  for (int i = 1; i < presets.length; i++) {
    final double diff = (presets[i] - value).abs();
    if (diff < bestDiff) {
      best = presets[i];
      bestDiff = diff;
    }
  }
  return best;
}

int _snapToAllowedInt(int value, List<int> options, int fallback) {
  return options.contains(value) ? value : fallback;
}

int clampAndRoundAvSync(int offsetMs) {
  final int clamped = offsetMs.clamp(kMinAvSyncOffsetMs, kMaxAvSyncOffsetMs);
  final int rounded =
      (clamped / kAvSyncOffsetStepMs).round() * kAvSyncOffsetStepMs;
  return rounded.clamp(kMinAvSyncOffsetMs, kMaxAvSyncOffsetMs);
}

double clampAndRoundVocalBandGamma(double gamma) {
  if (gamma.isNaN || gamma.isInfinite) return kDefaultVocalBandGamma;
  final double clamped = gamma.clamp(kMinVocalBandGamma, kMaxVocalBandGamma);
  final double rounded = (clamped * 10).round() / 10.0;
  return rounded.clamp(kMinVocalBandGamma, kMaxVocalBandGamma);
}

/// Persisted StageCast TV preferences stored in `stagecast_settings.json`
/// without altering the Drift SQLite schema.
@immutable
class AppSettings {
  const AppSettings({
    this.themeId = StageThemeId.midnightLounge,
    this.uiScale = 1.0,
    this.lyricsTextScale = 1.0,
    this.lyricsHighlightMode = LyricsHighlightMode.sweep,
    this.hudAutoHideSeconds = 3,
    this.remoteServerEnabled = true,
    this.remoteServerPort = kRemoteServerPort,
    this.showCornerQrBadge = true,
    this.defaultKaraokeSearch = true,
    this.smartOutroSkipEnabled = true,
    this.preloadNextTrackEnabled = true,
    this.defaultAvSyncOffsetMs = 0,
    this.vocalBandGamma = kDefaultVocalBandGamma,
    this.keepScreenAwake = true,
  });

  static const AppSettings defaults = AppSettings();

  final StageThemeId themeId;
  final double uiScale;
  final double lyricsTextScale;
  final LyricsHighlightMode lyricsHighlightMode;
  final int hudAutoHideSeconds;
  final bool remoteServerEnabled;
  final int remoteServerPort;
  final bool showCornerQrBadge;
  final bool defaultKaraokeSearch;
  final bool smartOutroSkipEnabled;
  final bool preloadNextTrackEnabled;
  final int defaultAvSyncOffsetMs;
  final double vocalBandGamma;
  final bool keepScreenAwake;

  StageTheme get theme => StageTheme.fromId(themeId);

  Duration? get hudAutoHideDuration =>
      hudAutoHideSeconds <= 0 ? null : Duration(seconds: hudAutoHideSeconds);

  AppSettings copyWith({
    StageThemeId? themeId,
    double? uiScale,
    double? lyricsTextScale,
    LyricsHighlightMode? lyricsHighlightMode,
    int? hudAutoHideSeconds,
    bool? remoteServerEnabled,
    int? remoteServerPort,
    bool? showCornerQrBadge,
    bool? defaultKaraokeSearch,
    bool? smartOutroSkipEnabled,
    bool? preloadNextTrackEnabled,
    int? defaultAvSyncOffsetMs,
    double? vocalBandGamma,
    bool? keepScreenAwake,
  }) {
    return AppSettings(
      themeId: themeId ?? this.themeId,
      uiScale: uiScale != null
          ? _snapToNearestDouble(uiScale, kUiScalePresets, this.uiScale)
          : this.uiScale,
      lyricsTextScale: lyricsTextScale != null
          ? _snapToNearestDouble(
              lyricsTextScale,
              kLyricsScalePresets,
              this.lyricsTextScale,
            )
          : this.lyricsTextScale,
      lyricsHighlightMode: lyricsHighlightMode ?? this.lyricsHighlightMode,
      hudAutoHideSeconds: hudAutoHideSeconds != null
          ? _snapToAllowedInt(
              hudAutoHideSeconds,
              kHudAutoHideOptions,
              this.hudAutoHideSeconds,
            )
          : this.hudAutoHideSeconds,
      remoteServerEnabled: remoteServerEnabled ?? this.remoteServerEnabled,
      remoteServerPort: remoteServerPort != null
          ? _snapToAllowedInt(
              remoteServerPort,
              kRemoteServerPortOptions,
              this.remoteServerPort,
            )
          : this.remoteServerPort,
      showCornerQrBadge: showCornerQrBadge ?? this.showCornerQrBadge,
      defaultKaraokeSearch: defaultKaraokeSearch ?? this.defaultKaraokeSearch,
      smartOutroSkipEnabled:
          smartOutroSkipEnabled ?? this.smartOutroSkipEnabled,
      preloadNextTrackEnabled:
          preloadNextTrackEnabled ?? this.preloadNextTrackEnabled,
      defaultAvSyncOffsetMs: defaultAvSyncOffsetMs != null
          ? clampAndRoundAvSync(defaultAvSyncOffsetMs)
          : this.defaultAvSyncOffsetMs,
      vocalBandGamma: vocalBandGamma != null
          ? clampAndRoundVocalBandGamma(vocalBandGamma)
          : this.vocalBandGamma,
      keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'themeId': themeId.key,
        'uiScale': uiScale,
        'lyricsTextScale': lyricsTextScale,
        'lyricsHighlightMode': lyricsHighlightMode.key,
        'hudAutoHideSeconds': hudAutoHideSeconds,
        'remoteServerEnabled': remoteServerEnabled,
        'remoteServerPort': remoteServerPort,
        'showCornerQrBadge': showCornerQrBadge,
        'defaultKaraokeSearch': defaultKaraokeSearch,
        'smartOutroSkipEnabled': smartOutroSkipEnabled,
        'preloadNextTrackEnabled': preloadNextTrackEnabled,
        'defaultAvSyncOffsetMs': defaultAvSyncOffsetMs,
        'vocalBandGamma': vocalBandGamma,
        'keepScreenAwake': keepScreenAwake,
      };

  factory AppSettings.fromJson(Map<String, Object?> json) {
    final Object? rawTheme = json['themeId'];
    final StageThemeId themeId =
        StageThemeId.fromKey(rawTheme is String ? rawTheme : null);

    final Object? rawUiScale = json['uiScale'];
    final double uiScale = rawUiScale is num
        ? _snapToNearestDouble(rawUiScale.toDouble(), kUiScalePresets, 1.0)
        : 1.0;

    final Object? rawLyricsScale = json['lyricsTextScale'];
    final double lyricsTextScale = rawLyricsScale is num
        ? _snapToNearestDouble(
            rawLyricsScale.toDouble(),
            kLyricsScalePresets,
            1.0,
          )
        : 1.0;

    final Object? rawLyricsMode = json['lyricsHighlightMode'];
    final LyricsHighlightMode lyricsHighlightMode =
        LyricsHighlightMode.fromKey(rawLyricsMode is String ? rawLyricsMode : null);

    final Object? rawHudSeconds = json['hudAutoHideSeconds'];
    final int hudAutoHideSeconds = rawHudSeconds is num
        ? _snapToAllowedInt(rawHudSeconds.round(), kHudAutoHideOptions, 3)
        : 3;

    final Object? rawPort = json['remoteServerPort'];
    final int remoteServerPort = rawPort is num
        ? _snapToAllowedInt(
            rawPort.round(),
            kRemoteServerPortOptions,
            kRemoteServerPort,
          )
        : kRemoteServerPort;

    final Object? rawSync = json['defaultAvSyncOffsetMs'];
    final int defaultAvSyncOffsetMs =
        rawSync is num ? clampAndRoundAvSync(rawSync.round()) : 0;

    final Object? rawVocalGamma = json['vocalBandGamma'];
    final double vocalBandGamma = rawVocalGamma is num
        ? clampAndRoundVocalBandGamma(rawVocalGamma.toDouble())
        : kDefaultVocalBandGamma;

    return AppSettings(
      themeId: themeId,
      uiScale: uiScale,
      lyricsTextScale: lyricsTextScale,
      lyricsHighlightMode: lyricsHighlightMode,
      hudAutoHideSeconds: hudAutoHideSeconds,
      remoteServerEnabled: json['remoteServerEnabled'] is bool
          ? json['remoteServerEnabled']! as bool
          : true,
      remoteServerPort: remoteServerPort,
      showCornerQrBadge: json['showCornerQrBadge'] is bool
          ? json['showCornerQrBadge']! as bool
          : true,
      defaultKaraokeSearch: json['defaultKaraokeSearch'] is bool
          ? json['defaultKaraokeSearch']! as bool
          : true,
      smartOutroSkipEnabled: json['smartOutroSkipEnabled'] is bool
          ? json['smartOutroSkipEnabled']! as bool
          : true,
      preloadNextTrackEnabled: json['preloadNextTrackEnabled'] is bool
          ? json['preloadNextTrackEnabled']! as bool
          : true,
      defaultAvSyncOffsetMs: defaultAvSyncOffsetMs,
      vocalBandGamma: vocalBandGamma,
      keepScreenAwake: json['keepScreenAwake'] is bool
          ? json['keepScreenAwake']! as bool
          : true,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AppSettings &&
        other.themeId == themeId &&
        other.uiScale == uiScale &&
        other.lyricsTextScale == lyricsTextScale &&
        other.lyricsHighlightMode == lyricsHighlightMode &&
        other.hudAutoHideSeconds == hudAutoHideSeconds &&
        other.remoteServerEnabled == remoteServerEnabled &&
        other.remoteServerPort == remoteServerPort &&
        other.showCornerQrBadge == showCornerQrBadge &&
        other.defaultKaraokeSearch == defaultKaraokeSearch &&
        other.smartOutroSkipEnabled == smartOutroSkipEnabled &&
        other.preloadNextTrackEnabled == preloadNextTrackEnabled &&
        other.defaultAvSyncOffsetMs == defaultAvSyncOffsetMs &&
        other.vocalBandGamma == vocalBandGamma &&
        other.keepScreenAwake == keepScreenAwake;
  }

  @override
  int get hashCode => Object.hash(
        themeId,
        uiScale,
        lyricsTextScale,
        lyricsHighlightMode,
        hudAutoHideSeconds,
        remoteServerEnabled,
        remoteServerPort,
        showCornerQrBadge,
        defaultKaraokeSearch,
        smartOutroSkipEnabled,
        preloadNextTrackEnabled,
        defaultAvSyncOffsetMs,
        vocalBandGamma,
        keepScreenAwake,
      );
}
