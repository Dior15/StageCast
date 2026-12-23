import 'package:flutter/material.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';

const List<double> kUiScalePresets = <double>[0.85, 0.90, 1.0, 1.10, 1.20];
const List<double> kLyricsScalePresets = <double>[0.85, 1.0, 1.15, 1.30];
const List<int> kHudAutoHideOptions = <int>[3, 5, 8, 12, 0];
const List<int> kRemoteServerPortOptions = <int>[8080, 8081, 8888, 9000];
const List<int> kMaxVideoHeightOptions = <int>[480, 720, 1080];
const List<int> kSeekStepSecondsOptions = <int>[5, 10, 15, 30];
const List<int> kOutroCountdownSecondsOptions = <int>[3, 5, 8, 10];
const List<int> kVocalBassKeepHzOptions = <int>[100, 130, 180];
const List<double> kSoundboardVolumePresets = <double>[
  0.0,
  0.25,
  0.50,
  0.75,
  1.0,
];
const List<int> kMaxGuestQueueLengthOptions = <int>[0, 10, 20, 50];

final RegExp _kFourDigitPinPattern = RegExp(r'^\d{4}$');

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

/// Alpha-blended background contrast style for `LyricsOverlay` (zero `Opacity`).
enum LyricsBackgroundStyle {
  none(
    key: 'none',
    label: 'Minimal (0%)',
    backgroundColor: Color(0x00000000),
  ),
  light(
    key: 'light',
    label: 'Light (45%)',
    backgroundColor: Color(0x73000000),
  ),
  standard(
    key: 'standard',
    label: 'Standard (70%)',
    backgroundColor: Color(0xB3000000),
  ),
  highContrast(
    key: 'high_contrast',
    label: 'High Contrast (90%)',
    backgroundColor: Color(0xE6000000),
  );

  const LyricsBackgroundStyle({
    required this.key,
    required this.label,
    required this.backgroundColor,
  });

  final String key;
  final String label;
  final Color backgroundColor;

  static LyricsBackgroundStyle fromKey(String? raw) {
    final String normalized = raw?.trim().toLowerCase() ?? '';
    for (final LyricsBackgroundStyle style in LyricsBackgroundStyle.values) {
      if (style.key == normalized || style.name.toLowerCase() == normalized) {
        return style;
      }
    }
    return LyricsBackgroundStyle.standard;
  }
}

/// Default lyrics visibility applied to newly queued/played tracks without saved
/// per-singer memory.
enum DefaultLyricsBehavior {
  autoSongsOnly(key: 'auto', label: 'Auto (Songs Only)'),
  alwaysOn(key: 'always_on', label: 'Always ON'),
  alwaysOff(key: 'always_off', label: 'Always OFF');

  const DefaultLyricsBehavior({
    required this.key,
    required this.label,
  });

  final String key;
  final String label;

  static DefaultLyricsBehavior fromKey(String? raw) {
    final String normalized = raw?.trim().toLowerCase() ?? '';
    for (final DefaultLyricsBehavior behavior in DefaultLyricsBehavior.values) {
      if (behavior.key == normalized ||
          behavior.name.toLowerCase() == normalized) {
        return behavior;
      }
    }
    return DefaultLyricsBehavior.autoSongsOnly;
  }
}

/// Lyrics source & YouTube captions fallback policy.
enum LyricsFallbackMode {
  lrclibAndAllCaptions(key: 'all', label: 'LRCLIB + All Captions'),
  lrclibAndManualCaptions(key: 'manual', label: 'LRCLIB + Manual Captions'),
  lrclibOnly(key: 'lrclib_only', label: 'LRCLIB Only');

  const LyricsFallbackMode({
    required this.key,
    required this.label,
  });

  final String key;
  final String label;

  static LyricsFallbackMode fromKey(String? raw) {
    final String normalized = raw?.trim().toLowerCase() ?? '';
    for (final LyricsFallbackMode mode in LyricsFallbackMode.values) {
      if (mode.key == normalized || mode.name.toLowerCase() == normalized) {
        return mode;
      }
    }
    return LyricsFallbackMode.lrclibAndAllCaptions;
  }
}

/// Preferred YouTube caption fallback language.
enum CaptionLanguagePref {
  english(key: 'en', label: 'English (en)', languageCode: 'en'),
  any(key: 'any', label: 'Any (Original)', languageCode: 'any'),
  spanish(key: 'es', label: 'Spanish (es)', languageCode: 'es'),
  japanese(key: 'ja', label: 'Japanese (ja)', languageCode: 'ja'),
  korean(key: 'ko', label: 'Korean (ko)', languageCode: 'ko'),
  filipino(key: 'fil', label: 'Filipino (fil/tl)', languageCode: 'fil'),
  chinese(key: 'zh', label: 'Chinese (zh)', languageCode: 'zh'),
  french(key: 'fr', label: 'French (fr)', languageCode: 'fr'),
  portuguese(key: 'pt', label: 'Portuguese (pt)', languageCode: 'pt');

  const CaptionLanguagePref({
    required this.key,
    required this.label,
    required this.languageCode,
  });

  final String key;
  final String label;
  final String languageCode;

  static CaptionLanguagePref fromKey(String? raw) {
    final String normalized = raw?.trim().toLowerCase() ?? '';
    for (final CaptionLanguagePref lang in CaptionLanguagePref.values) {
      if (lang.key == normalized ||
          lang.languageCode == normalized ||
          lang.name.toLowerCase() == normalized) {
        return lang;
      }
    }
    return CaptionLanguagePref.english;
  }
}

/// Video scaling mode applied to native Media3 `AspectRatioFrameLayout`.
enum VideoResizeMode {
  fit(key: 'fit', label: 'Fit (Original)'),
  fill(key: 'fill', label: 'Fill (Crop)');

  const VideoResizeMode({
    required this.key,
    required this.label,
  });

  final String key;
  final String label;

  static VideoResizeMode fromKey(String? raw) {
    final String normalized = raw?.trim().toLowerCase() ?? '';
    for (final VideoResizeMode mode in VideoResizeMode.values) {
      if (mode.key == normalized || mode.name.toLowerCase() == normalized) {
        return mode;
      }
    }
    return VideoResizeMode.fit;
  }
}

/// Smart outro silence detection sensitivity mapped to RMS threshold and
/// consecutive 250 ms windows.
enum OutroSilenceSensitivity {
  quiet(
    key: 'quiet',
    label: 'Quiet (-50 dB / 5s)',
    thresholdDbfs: -50.0,
    requiredWindows: 20,
  ),
  balanced(
    key: 'balanced',
    label: 'Balanced (-45 dB / 4s)',
    thresholdDbfs: -45.0,
    requiredWindows: 16,
  ),
  fast(
    key: 'fast',
    label: 'Fast (-38 dB / 2.5s)',
    thresholdDbfs: -38.0,
    requiredWindows: 10,
  );

  const OutroSilenceSensitivity({
    required this.key,
    required this.label,
    required this.thresholdDbfs,
    required this.requiredWindows,
  });

  final String key;
  final String label;
  final double thresholdDbfs;
  final int requiredWindows;

  static OutroSilenceSensitivity fromKey(String? raw) {
    final String normalized = raw?.trim().toLowerCase() ?? '';
    for (final OutroSilenceSensitivity s in OutroSilenceSensitivity.values) {
      if (s.key == normalized || s.name.toLowerCase() == normalized) {
        return s;
      }
    }
    return OutroSilenceSensitivity.balanced;
  }
}

/// Formats a UI or lyrics scale factor as a percentage (e.g. `100%`).
String formatScalePercent(double scale) => '${(scale * 100).round()}%';

/// Formats a HUD auto-hide timeout option (`0` = `Never`).
String formatHudAutoHide(int seconds) => seconds <= 0 ? 'Never' : '${seconds}s';

/// Formats vocal-cut bass preservation cutoff frequency for TV UI.
String formatBassKeepHz(int hz) {
  if (hz <= 100) return '$hz Hz (Tight)';
  if (hz >= 180) return '$hz Hz (Warm)';
  return '$hz Hz (Balanced)';
}

double _snapToNearestDouble(
  double value,
  List<double> presets,
  double fallback,
) {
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

int clampAndRoundLyricsTimingOffset(int offsetMs) {
  final int clamped =
      offsetMs.clamp(kMinLyricsTimingOffsetMs, kMaxLyricsTimingOffsetMs);
  final int rounded =
      (clamped / kLyricsTimingOffsetStepMs).round() * kLyricsTimingOffsetStepMs;
  return rounded.clamp(kMinLyricsTimingOffsetMs, kMaxLyricsTimingOffsetMs);
}

double clampAndRoundVocalBandGamma(double gamma) {
  if (gamma.isNaN || gamma.isInfinite) return kDefaultVocalBandGamma;
  final double clamped = gamma.clamp(kMinVocalBandGamma, kMaxVocalBandGamma);
  final double rounded = (clamped * 10).round() / 10.0;
  return rounded.clamp(kMinVocalBandGamma, kMaxVocalBandGamma);
}

double clampAndRoundDefaultVocalCutVolume(double volume) {
  if (volume.isNaN || volume.isInfinite) return kDefaultVocalCutVolume;
  final double clamped =
      volume.clamp(kMinDefaultVocalCutVolume, kMaxDefaultVocalCutVolume);
  final double rounded = (clamped * 10).round() / 10.0;
  return rounded.clamp(kMinDefaultVocalCutVolume, kMaxDefaultVocalCutVolume);
}

String? sanitizeHostPin(String? rawPin) {
  if (rawPin == null) return null;
  final String trimmed = rawPin.trim();
  return _kFourDigitPinPattern.hasMatch(trimmed) ? trimmed : null;
}

/// Persisted StageCast TV preferences stored in `stagecast_settings.json`
/// without altering the Drift SQLite schema.
@immutable
class AppSettings {
  const AppSettings({
    // Appearance
    this.themeId = StageThemeId.midnightLounge,
    this.uiScale = 1.0,
    this.hudAutoHideSeconds = 3,
    this.reduceAnimations = false,
    this.showRemoteHints = true,
    this.showHomeRecentPlays = true,
    // Lyrics
    this.lyricsTextScale = 1.0,
    this.lyricsHighlightMode = LyricsHighlightMode.sweep,
    this.lyricsBackgroundStyle = LyricsBackgroundStyle.standard,
    this.defaultLyricsBehavior = DefaultLyricsBehavior.autoSongsOnly,
    this.lyricsTimingOffsetMs = 0,
    this.showLyricsCountdown = true,
    this.lyricsFallbackMode = LyricsFallbackMode.lrclibAndAllCaptions,
    this.preferredCaptionLanguage = CaptionLanguagePref.english,
    // Audio & DSP
    this.defaultAvSyncOffsetMs = 0,
    this.vocalBandGamma = kDefaultVocalBandGamma,
    this.defaultVocalCutVolume = kDefaultVocalCutVolume,
    this.vocalBassKeepHz = kDefaultVocalBassKeepHz,
    this.soundboardVolume = 1.0,
    // Playback
    this.maxVideoHeight = kMaxVideoHeight,
    this.videoResizeMode = VideoResizeMode.fit,
    this.seekStepSeconds = kDefaultSeekStepSeconds,
    this.quickKeyStepEnabled = true,
    this.defaultKaraokeSearch = true,
    this.smartOutroSkipEnabled = true,
    this.outroCountdownSeconds = kOutroCountdownSeconds,
    this.outroSilenceSensitivity = OutroSilenceSensitivity.balanced,
    this.preloadNextTrackEnabled = true,
    this.rememberSingerPrefs = true,
    this.keepScreenAwake = true,
    // Phone Remote
    this.remoteServerEnabled = true,
    this.remoteServerPort = kRemoteServerPort,
    this.showCornerQrBadge = true,
    this.hostPin,
    this.hostLocked = false,
    this.allowGuestPlaybackControls = true,
    this.allowGuestQueueReorder = true,
    this.allowGuestSfx = true,
    this.maxGuestQueueLength = 0,
  });

  static const AppSettings defaults = AppSettings();

  // Appearance
  final StageThemeId themeId;
  final double uiScale;
  final int hudAutoHideSeconds;
  final bool reduceAnimations;
  final bool showRemoteHints;
  final bool showHomeRecentPlays;

  // Lyrics
  final double lyricsTextScale;
  final LyricsHighlightMode lyricsHighlightMode;
  final LyricsBackgroundStyle lyricsBackgroundStyle;
  final DefaultLyricsBehavior defaultLyricsBehavior;
  final int lyricsTimingOffsetMs;
  final bool showLyricsCountdown;
  final LyricsFallbackMode lyricsFallbackMode;
  final CaptionLanguagePref preferredCaptionLanguage;

  // Audio & DSP
  final int defaultAvSyncOffsetMs;
  final double vocalBandGamma;
  final double defaultVocalCutVolume;
  final int vocalBassKeepHz;
  final double soundboardVolume;

  // Playback
  final int maxVideoHeight;
  final VideoResizeMode videoResizeMode;
  final int seekStepSeconds;
  final bool quickKeyStepEnabled;
  final bool defaultKaraokeSearch;
  final bool smartOutroSkipEnabled;
  final int outroCountdownSeconds;
  final OutroSilenceSensitivity outroSilenceSensitivity;
  final bool preloadNextTrackEnabled;
  final bool rememberSingerPrefs;
  final bool keepScreenAwake;

  // Phone Remote
  final bool remoteServerEnabled;
  final int remoteServerPort;
  final bool showCornerQrBadge;
  final String? hostPin;
  final bool hostLocked;
  final bool allowGuestPlaybackControls;
  final bool allowGuestQueueReorder;
  final bool allowGuestSfx;
  final int maxGuestQueueLength;

  StageTheme get theme => StageTheme.fromId(themeId);

  Duration? get hudAutoHideDuration =>
      hudAutoHideSeconds <= 0 ? null : Duration(seconds: hudAutoHideSeconds);

  AppSettings copyWith({
    StageThemeId? themeId,
    double? uiScale,
    int? hudAutoHideSeconds,
    bool? reduceAnimations,
    bool? showRemoteHints,
    bool? showHomeRecentPlays,
    double? lyricsTextScale,
    LyricsHighlightMode? lyricsHighlightMode,
    LyricsBackgroundStyle? lyricsBackgroundStyle,
    DefaultLyricsBehavior? defaultLyricsBehavior,
    int? lyricsTimingOffsetMs,
    bool? showLyricsCountdown,
    LyricsFallbackMode? lyricsFallbackMode,
    CaptionLanguagePref? preferredCaptionLanguage,
    int? defaultAvSyncOffsetMs,
    double? vocalBandGamma,
    double? defaultVocalCutVolume,
    int? vocalBassKeepHz,
    double? soundboardVolume,
    int? maxVideoHeight,
    VideoResizeMode? videoResizeMode,
    int? seekStepSeconds,
    bool? quickKeyStepEnabled,
    bool? defaultKaraokeSearch,
    bool? smartOutroSkipEnabled,
    int? outroCountdownSeconds,
    OutroSilenceSensitivity? outroSilenceSensitivity,
    bool? preloadNextTrackEnabled,
    bool? rememberSingerPrefs,
    bool? keepScreenAwake,
    bool? remoteServerEnabled,
    int? remoteServerPort,
    bool? showCornerQrBadge,
    String? hostPin,
    bool clearHostPin = false,
    bool? hostLocked,
    bool? allowGuestPlaybackControls,
    bool? allowGuestQueueReorder,
    bool? allowGuestSfx,
    int? maxGuestQueueLength,
  }) {
    final String? nextHostPin = clearHostPin
        ? null
        : (hostPin != null ? sanitizeHostPin(hostPin) : this.hostPin);
    final bool nextHostLocked =
        nextHostPin == null ? false : (hostLocked ?? this.hostLocked);

    return AppSettings(
      themeId: themeId ?? this.themeId,
      uiScale: uiScale != null
          ? _snapToNearestDouble(uiScale, kUiScalePresets, this.uiScale)
          : this.uiScale,
      hudAutoHideSeconds: hudAutoHideSeconds != null
          ? _snapToAllowedInt(
              hudAutoHideSeconds,
              kHudAutoHideOptions,
              this.hudAutoHideSeconds,
            )
          : this.hudAutoHideSeconds,
      reduceAnimations: reduceAnimations ?? this.reduceAnimations,
      showRemoteHints: showRemoteHints ?? this.showRemoteHints,
      showHomeRecentPlays: showHomeRecentPlays ?? this.showHomeRecentPlays,
      lyricsTextScale: lyricsTextScale != null
          ? _snapToNearestDouble(
              lyricsTextScale,
              kLyricsScalePresets,
              this.lyricsTextScale,
            )
          : this.lyricsTextScale,
      lyricsHighlightMode: lyricsHighlightMode ?? this.lyricsHighlightMode,
      lyricsBackgroundStyle:
          lyricsBackgroundStyle ?? this.lyricsBackgroundStyle,
      defaultLyricsBehavior:
          defaultLyricsBehavior ?? this.defaultLyricsBehavior,
      lyricsTimingOffsetMs: lyricsTimingOffsetMs != null
          ? clampAndRoundLyricsTimingOffset(lyricsTimingOffsetMs)
          : this.lyricsTimingOffsetMs,
      showLyricsCountdown: showLyricsCountdown ?? this.showLyricsCountdown,
      lyricsFallbackMode: lyricsFallbackMode ?? this.lyricsFallbackMode,
      preferredCaptionLanguage:
          preferredCaptionLanguage ?? this.preferredCaptionLanguage,
      defaultAvSyncOffsetMs: defaultAvSyncOffsetMs != null
          ? clampAndRoundAvSync(defaultAvSyncOffsetMs)
          : this.defaultAvSyncOffsetMs,
      vocalBandGamma: vocalBandGamma != null
          ? clampAndRoundVocalBandGamma(vocalBandGamma)
          : this.vocalBandGamma,
      defaultVocalCutVolume: defaultVocalCutVolume != null
          ? clampAndRoundDefaultVocalCutVolume(defaultVocalCutVolume)
          : this.defaultVocalCutVolume,
      vocalBassKeepHz: vocalBassKeepHz != null
          ? _snapToAllowedInt(
              vocalBassKeepHz,
              kVocalBassKeepHzOptions,
              this.vocalBassKeepHz,
            )
          : this.vocalBassKeepHz,
      soundboardVolume: soundboardVolume != null
          ? _snapToNearestDouble(
              soundboardVolume,
              kSoundboardVolumePresets,
              this.soundboardVolume,
            )
          : this.soundboardVolume,
      maxVideoHeight: maxVideoHeight != null
          ? _snapToAllowedInt(
              maxVideoHeight.clamp(480, kMaxVideoHeight),
              kMaxVideoHeightOptions,
              this.maxVideoHeight,
            )
          : this.maxVideoHeight,
      videoResizeMode: videoResizeMode ?? this.videoResizeMode,
      seekStepSeconds: seekStepSeconds != null
          ? _snapToAllowedInt(
              seekStepSeconds,
              kSeekStepSecondsOptions,
              this.seekStepSeconds,
            )
          : this.seekStepSeconds,
      quickKeyStepEnabled: quickKeyStepEnabled ?? this.quickKeyStepEnabled,
      defaultKaraokeSearch: defaultKaraokeSearch ?? this.defaultKaraokeSearch,
      smartOutroSkipEnabled:
          smartOutroSkipEnabled ?? this.smartOutroSkipEnabled,
      outroCountdownSeconds: outroCountdownSeconds != null
          ? _snapToAllowedInt(
              outroCountdownSeconds,
              kOutroCountdownSecondsOptions,
              this.outroCountdownSeconds,
            )
          : this.outroCountdownSeconds,
      outroSilenceSensitivity:
          outroSilenceSensitivity ?? this.outroSilenceSensitivity,
      preloadNextTrackEnabled:
          preloadNextTrackEnabled ?? this.preloadNextTrackEnabled,
      rememberSingerPrefs: rememberSingerPrefs ?? this.rememberSingerPrefs,
      keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
      remoteServerEnabled: remoteServerEnabled ?? this.remoteServerEnabled,
      remoteServerPort: remoteServerPort != null
          ? _snapToAllowedInt(
              remoteServerPort,
              kRemoteServerPortOptions,
              this.remoteServerPort,
            )
          : this.remoteServerPort,
      showCornerQrBadge: showCornerQrBadge ?? this.showCornerQrBadge,
      hostPin: nextHostPin,
      hostLocked: nextHostLocked,
      allowGuestPlaybackControls:
          allowGuestPlaybackControls ?? this.allowGuestPlaybackControls,
      allowGuestQueueReorder:
          allowGuestQueueReorder ?? this.allowGuestQueueReorder,
      allowGuestSfx: allowGuestSfx ?? this.allowGuestSfx,
      maxGuestQueueLength: maxGuestQueueLength != null
          ? _snapToAllowedInt(
              maxGuestQueueLength,
              kMaxGuestQueueLengthOptions,
              this.maxGuestQueueLength,
            )
          : this.maxGuestQueueLength,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'themeId': themeId.key,
        'uiScale': uiScale,
        'hudAutoHideSeconds': hudAutoHideSeconds,
        'reduceAnimations': reduceAnimations,
        'showRemoteHints': showRemoteHints,
        'showHomeRecentPlays': showHomeRecentPlays,
        'lyricsTextScale': lyricsTextScale,
        'lyricsHighlightMode': lyricsHighlightMode.key,
        'lyricsBackgroundStyle': lyricsBackgroundStyle.key,
        'defaultLyricsBehavior': defaultLyricsBehavior.key,
        'lyricsTimingOffsetMs': lyricsTimingOffsetMs,
        'showLyricsCountdown': showLyricsCountdown,
        'lyricsFallbackMode': lyricsFallbackMode.key,
        'preferredCaptionLanguage': preferredCaptionLanguage.key,
        'defaultAvSyncOffsetMs': defaultAvSyncOffsetMs,
        'vocalBandGamma': vocalBandGamma,
        'defaultVocalCutVolume': defaultVocalCutVolume,
        'vocalBassKeepHz': vocalBassKeepHz,
        'soundboardVolume': soundboardVolume,
        'maxVideoHeight': maxVideoHeight,
        'videoResizeMode': videoResizeMode.key,
        'seekStepSeconds': seekStepSeconds,
        'quickKeyStepEnabled': quickKeyStepEnabled,
        'defaultKaraokeSearch': defaultKaraokeSearch,
        'smartOutroSkipEnabled': smartOutroSkipEnabled,
        'outroCountdownSeconds': outroCountdownSeconds,
        'outroSilenceSensitivity': outroSilenceSensitivity.key,
        'preloadNextTrackEnabled': preloadNextTrackEnabled,
        'rememberSingerPrefs': rememberSingerPrefs,
        'keepScreenAwake': keepScreenAwake,
        'remoteServerEnabled': remoteServerEnabled,
        'remoteServerPort': remoteServerPort,
        'showCornerQrBadge': showCornerQrBadge,
        'hostPin': hostPin,
        'hostLocked': hostLocked,
        'allowGuestPlaybackControls': allowGuestPlaybackControls,
        'allowGuestQueueReorder': allowGuestQueueReorder,
        'allowGuestSfx': allowGuestSfx,
        'maxGuestQueueLength': maxGuestQueueLength,
      };

  factory AppSettings.fromJson(Map<String, Object?> json) {
    bool readBool(String key, bool fallback) {
      final Object? v = json[key];
      return v is bool ? v : fallback;
    }

    String? readString(String key) {
      final Object? v = json[key];
      return v is String ? v : null;
    }

    final Object? rawUiScale = json['uiScale'];
    final double uiScale = rawUiScale is num
        ? _snapToNearestDouble(rawUiScale.toDouble(), kUiScalePresets, 1.0)
        : 1.0;

    final Object? rawHudSeconds = json['hudAutoHideSeconds'];
    final int hudAutoHideSeconds = rawHudSeconds is num
        ? _snapToAllowedInt(rawHudSeconds.round(), kHudAutoHideOptions, 3)
        : 3;

    final Object? rawLyricsScale = json['lyricsTextScale'];
    final double lyricsTextScale = rawLyricsScale is num
        ? _snapToNearestDouble(
            rawLyricsScale.toDouble(),
            kLyricsScalePresets,
            1.0,
          )
        : 1.0;

    final Object? rawLyricsOffset = json['lyricsTimingOffsetMs'];
    final int lyricsTimingOffsetMs = rawLyricsOffset is num
        ? clampAndRoundLyricsTimingOffset(rawLyricsOffset.round())
        : 0;

    final Object? rawSync = json['defaultAvSyncOffsetMs'];
    final int defaultAvSyncOffsetMs =
        rawSync is num ? clampAndRoundAvSync(rawSync.round()) : 0;

    final Object? rawVocalGamma = json['vocalBandGamma'];
    final double vocalBandGamma = rawVocalGamma is num
        ? clampAndRoundVocalBandGamma(rawVocalGamma.toDouble())
        : kDefaultVocalBandGamma;

    final Object? rawDefaultVocalCut = json['defaultVocalCutVolume'];
    final double defaultVocalCutVolume = rawDefaultVocalCut is num
        ? clampAndRoundDefaultVocalCutVolume(rawDefaultVocalCut.toDouble())
        : kDefaultVocalCutVolume;

    final Object? rawBassKeep = json['vocalBassKeepHz'];
    final int vocalBassKeepHz = rawBassKeep is num
        ? _snapToAllowedInt(
            rawBassKeep.round(),
            kVocalBassKeepHzOptions,
            kDefaultVocalBassKeepHz,
          )
        : kDefaultVocalBassKeepHz;

    final Object? rawSfxVol = json['soundboardVolume'];
    final double soundboardVolume = rawSfxVol is num
        ? _snapToNearestDouble(
            rawSfxVol.toDouble(),
            kSoundboardVolumePresets,
            1.0,
          )
        : 1.0;

    final Object? rawMaxHeight = json['maxVideoHeight'];
    final int maxVideoHeight = rawMaxHeight is num
        ? _snapToAllowedInt(
            rawMaxHeight.round(),
            kMaxVideoHeightOptions,
            kMaxVideoHeight,
          )
        : kMaxVideoHeight;

    final Object? rawSeekStep = json['seekStepSeconds'];
    final int seekStepSeconds = rawSeekStep is num
        ? _snapToAllowedInt(
            rawSeekStep.round(),
            kSeekStepSecondsOptions,
            kDefaultSeekStepSeconds,
          )
        : kDefaultSeekStepSeconds;

    final Object? rawOutroCountdown = json['outroCountdownSeconds'];
    final int outroCountdownSeconds = rawOutroCountdown is num
        ? _snapToAllowedInt(
            rawOutroCountdown.round(),
            kOutroCountdownSecondsOptions,
            kOutroCountdownSeconds,
          )
        : kOutroCountdownSeconds;

    final Object? rawPort = json['remoteServerPort'];
    final int remoteServerPort = rawPort is num
        ? _snapToAllowedInt(
            rawPort.round(),
            kRemoteServerPortOptions,
            kRemoteServerPort,
          )
        : kRemoteServerPort;

    final String? hostPin = sanitizeHostPin(readString('hostPin'));
    final bool hostLocked =
        hostPin != null && readBool('hostLocked', false);

    final Object? rawMaxQueue = json['maxGuestQueueLength'];
    final int maxGuestQueueLength = rawMaxQueue is num
        ? _snapToAllowedInt(
            rawMaxQueue.round(),
            kMaxGuestQueueLengthOptions,
            0,
          )
        : 0;

    return AppSettings(
      themeId: StageThemeId.fromKey(readString('themeId')),
      uiScale: uiScale,
      hudAutoHideSeconds: hudAutoHideSeconds,
      reduceAnimations: readBool('reduceAnimations', false),
      showRemoteHints: readBool('showRemoteHints', true),
      showHomeRecentPlays: readBool('showHomeRecentPlays', true),
      lyricsTextScale: lyricsTextScale,
      lyricsHighlightMode:
          LyricsHighlightMode.fromKey(readString('lyricsHighlightMode')),
      lyricsBackgroundStyle:
          LyricsBackgroundStyle.fromKey(readString('lyricsBackgroundStyle')),
      defaultLyricsBehavior:
          DefaultLyricsBehavior.fromKey(readString('defaultLyricsBehavior')),
      lyricsTimingOffsetMs: lyricsTimingOffsetMs,
      showLyricsCountdown: readBool('showLyricsCountdown', true),
      lyricsFallbackMode:
          LyricsFallbackMode.fromKey(readString('lyricsFallbackMode')),
      preferredCaptionLanguage:
          CaptionLanguagePref.fromKey(readString('preferredCaptionLanguage')),
      defaultAvSyncOffsetMs: defaultAvSyncOffsetMs,
      vocalBandGamma: vocalBandGamma,
      defaultVocalCutVolume: defaultVocalCutVolume,
      vocalBassKeepHz: vocalBassKeepHz,
      soundboardVolume: soundboardVolume,
      maxVideoHeight: maxVideoHeight,
      videoResizeMode: VideoResizeMode.fromKey(readString('videoResizeMode')),
      seekStepSeconds: seekStepSeconds,
      quickKeyStepEnabled: readBool('quickKeyStepEnabled', true),
      defaultKaraokeSearch: readBool('defaultKaraokeSearch', true),
      smartOutroSkipEnabled: readBool('smartOutroSkipEnabled', true),
      outroCountdownSeconds: outroCountdownSeconds,
      outroSilenceSensitivity: OutroSilenceSensitivity.fromKey(
        readString('outroSilenceSensitivity'),
      ),
      preloadNextTrackEnabled: readBool('preloadNextTrackEnabled', true),
      rememberSingerPrefs: readBool('rememberSingerPrefs', true),
      keepScreenAwake: readBool('keepScreenAwake', true),
      remoteServerEnabled: readBool('remoteServerEnabled', true),
      remoteServerPort: remoteServerPort,
      showCornerQrBadge: readBool('showCornerQrBadge', true),
      hostPin: hostPin,
      hostLocked: hostLocked,
      allowGuestPlaybackControls: readBool('allowGuestPlaybackControls', true),
      allowGuestQueueReorder: readBool('allowGuestQueueReorder', true),
      allowGuestSfx: readBool('allowGuestSfx', true),
      maxGuestQueueLength: maxGuestQueueLength,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AppSettings &&
        other.themeId == themeId &&
        other.uiScale == uiScale &&
        other.hudAutoHideSeconds == hudAutoHideSeconds &&
        other.reduceAnimations == reduceAnimations &&
        other.showRemoteHints == showRemoteHints &&
        other.showHomeRecentPlays == showHomeRecentPlays &&
        other.lyricsTextScale == lyricsTextScale &&
        other.lyricsHighlightMode == lyricsHighlightMode &&
        other.lyricsBackgroundStyle == lyricsBackgroundStyle &&
        other.defaultLyricsBehavior == defaultLyricsBehavior &&
        other.lyricsTimingOffsetMs == lyricsTimingOffsetMs &&
        other.showLyricsCountdown == showLyricsCountdown &&
        other.lyricsFallbackMode == lyricsFallbackMode &&
        other.preferredCaptionLanguage == preferredCaptionLanguage &&
        other.defaultAvSyncOffsetMs == defaultAvSyncOffsetMs &&
        other.vocalBandGamma == vocalBandGamma &&
        other.defaultVocalCutVolume == defaultVocalCutVolume &&
        other.vocalBassKeepHz == vocalBassKeepHz &&
        other.soundboardVolume == soundboardVolume &&
        other.maxVideoHeight == maxVideoHeight &&
        other.videoResizeMode == videoResizeMode &&
        other.seekStepSeconds == seekStepSeconds &&
        other.quickKeyStepEnabled == quickKeyStepEnabled &&
        other.defaultKaraokeSearch == defaultKaraokeSearch &&
        other.smartOutroSkipEnabled == smartOutroSkipEnabled &&
        other.outroCountdownSeconds == outroCountdownSeconds &&
        other.outroSilenceSensitivity == outroSilenceSensitivity &&
        other.preloadNextTrackEnabled == preloadNextTrackEnabled &&
        other.rememberSingerPrefs == rememberSingerPrefs &&
        other.keepScreenAwake == keepScreenAwake &&
        other.remoteServerEnabled == remoteServerEnabled &&
        other.remoteServerPort == remoteServerPort &&
        other.showCornerQrBadge == showCornerQrBadge &&
        other.hostPin == hostPin &&
        other.hostLocked == hostLocked &&
        other.allowGuestPlaybackControls == allowGuestPlaybackControls &&
        other.allowGuestQueueReorder == allowGuestQueueReorder &&
        other.allowGuestSfx == allowGuestSfx &&
        other.maxGuestQueueLength == maxGuestQueueLength;
  }

  @override
  int get hashCode => Object.hashAll(<Object?>[
        themeId,
        uiScale,
        hudAutoHideSeconds,
        reduceAnimations,
        showRemoteHints,
        showHomeRecentPlays,
        lyricsTextScale,
        lyricsHighlightMode,
        lyricsBackgroundStyle,
        defaultLyricsBehavior,
        lyricsTimingOffsetMs,
        showLyricsCountdown,
        lyricsFallbackMode,
        preferredCaptionLanguage,
        defaultAvSyncOffsetMs,
        vocalBandGamma,
        defaultVocalCutVolume,
        vocalBassKeepHz,
        soundboardVolume,
        maxVideoHeight,
        videoResizeMode,
        seekStepSeconds,
        quickKeyStepEnabled,
        defaultKaraokeSearch,
        smartOutroSkipEnabled,
        outroCountdownSeconds,
        outroSilenceSensitivity,
        preloadNextTrackEnabled,
        rememberSingerPrefs,
        keepScreenAwake,
        remoteServerEnabled,
        remoteServerPort,
        showCornerQrBadge,
        hostPin,
        hostLocked,
        allowGuestPlaybackControls,
        allowGuestQueueReorder,
        allowGuestSfx,
        maxGuestQueueLength,
      ]);
}
