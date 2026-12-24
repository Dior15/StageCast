import 'package:flutter/material.dart';

/// Native platform channel and PlatformView identifiers.
const String kPlayerMethodChannel = 'com.stagecast.tv/player';
const String kPlayerEventChannel = 'com.stagecast.tv/player_events';
const String kExtractorMethodChannel = 'com.stagecast.tv/extractor';
const String kKaraokeSurfaceViewType = 'com.stagecast.tv/karaoke_surface';

/// Local guest remote HTTP/WebSocket server defaults.
const int kRemoteServerPort = 8080;
const String kRemoteHtmlAssetPath = 'assets/web/remote.html';
const Set<String> kAllowedSfxIds = <String>{
  'applause',
  'airhorn',
  'cheer',
  'drumroll',
};

/// 10-foot TV overscan safe-area padding (dp).
const double kOverscanHorizontal = 48.0;
const double kOverscanVertical = 27.0;
const double kDrawerWidth = 380.0;

/// Hardware-safe media & image cache constraints for 2 GB RAM dongles.
const int kThumbnailCacheWidth = 320;
const int kMaxVideoHeight = 1080;
const int kMaxVideoFps = 30;

/// TV HUD and remote interaction timing constants.
const Duration kHudAutoHideDuration = Duration(seconds: 3);
const Duration kToastDuration = Duration(milliseconds: 1400);
const Duration kDoubleBackExitWindow = Duration(seconds: 2);
const Duration kLongPressRightThreshold = Duration(milliseconds: 450);

/// DSP bounds enforced in both Dart and Kotlin.
const int kMinSemitones = -6;
const int kMaxSemitones = 6;
const double kMinTempo = 0.75;
const double kMaxTempo = 1.25;
const double kTempoStep = 0.05;
const double kMinVocalVolume = 0.0;
const double kMaxVocalVolume = 1.0;
const double kVocalVolumeStep = 0.10;
const double kDefaultVocalCutVolume = 0.0;
const double kMinDefaultVocalCutVolume = 0.0;
const double kMaxDefaultVocalCutVolume = 0.50;
const int kDefaultVocalBassKeepHz = 130;
const int kDefaultSeekStepSeconds = 10;
const double kMinVocalBandGamma = 1.0;
const double kMaxVocalBandGamma = 1.8;
const double kVocalBandGammaStep = 0.1;
const double kDefaultVocalBandGamma = 1.4;
const int kMinAvSyncOffsetMs = -250;
const int kMaxAvSyncOffsetMs = 250;
const int kAvSyncOffsetStepMs = 25;
const int kMinLyricsTimingOffsetMs = -2000;
const int kMaxLyricsTimingOffsetMs = 2000;
const int kLyricsTimingOffsetStepMs = 100;

/// Smart outro, next-track preload, and CDN retry constants.
const double kOutroTriggerProgress = 0.80;
const int kOutroCountdownSeconds = 5;
const double kPreloadTriggerProgress = 0.80;
const Duration kPreloadedStreamMaxAge = Duration(minutes: 30);
const int kMaxCdnPlaybackRetries = 2;

/// Midnight Lounge Stage color tokens (no BackdropFilter / Opacity layers).
const Color kStageBackground = Color(0xFF03050A);
const Color kStageSurface = Color(0xFF111726);
const Color kStageSurfaceElevated = Color(0xFF182135);
const Color kHudSurface = Color(0xE60B101B);
const Color kHudSurfaceElevated = Color(0xF2121929);
const Color kCornerBadgeSurface = Color(0xB30B101B);
const Color kModalBackdrop = Color(0xF203050A);
const Color kHudBorder = Color(0x28FFFFFF);
const Color kHudBorderStrong = Color(0x45FFFFFF);
const Color kFocusCyan = Color(0xFF00E5FF);
const Color kFocusSurface = Color(0xFF0E3142);
const Color kSelectedSurface = Color(0xFF143547);
const Color kSelectedBorder = Color(0xFF00B8D4);
const Color kStageViolet = Color(0xFF9D4EDD);
const Color kStageMagenta = Color(0xFFF72585);
const Color kStageAccentGlow = Color(0x2400E5FF);
const Color kStageVioletGlow = Color(0x269D4EDD);
const Color kStatusGreen = Color(0xFF3FB950);
const Color kStatusAmber = Color(0xFFF59E0B);
const Color kStatusRed = Color(0xFFF85149);
const Color kTextPrimary = Color(0xFFF3F7FF);
const Color kTextSecondary = Color(0xFFB8C4D8);
const Color kTextMuted = Color(0xFF8492A8);

/// Synced LRCLIB lyrics overlay palette and tick cadence (no blur/Opacity).
const Color kLyricsOverlayBg = Color(0xB3000000);
const Color kLyricsActiveColor = Color(0xFFFFD54F);
const Color kLyricsUnsungColor = Color(0xD9FFFFFF);
const Color kLyricsNextColor = Color(0xFFC5D0E0);
const Duration kLyricsSyncInterval = Duration(milliseconds: 100);
const Duration kLyricsSweepTickInterval = Duration(milliseconds: 33);

/// Formats a semitone transposition offset for TV HUD displays.
String formatSemitones(int semitones) {
  if (semitones > 0) return '+$semitones st';
  return '$semitones st';
}

/// Formats a compact semitone offset without units (e.g. `Key: -2`).
String formatKeyShort(int semitones) {
  if (semitones > 0) return '+$semitones';
  return '$semitones';
}

/// Formats a lead vocal volume level (`0.0`..`1.0`) as a percentage (e.g. `20%`).
String formatVocalVolume(double volume) {
  final int pct =
      (volume.clamp(kMinVocalVolume, kMaxVocalVolume) * 100).round();
  return '$pct%';
}

/// Formats STFT vocal-band selectivity gamma (`1.0`..`1.8`) for TV UI.
String formatVocalBandGamma(double gamma) {
  final double clamped =
      gamma.clamp(kMinVocalBandGamma, kMaxVocalBandGamma);
  final String numStr = clamped.toStringAsFixed(1);
  if (clamped <= 1.15) return '$numStr Aggressive';
  if (clamped <= 1.35) return '$numStr Tight';
  if (clamped <= 1.55) return '$numStr Balanced';
  return '$numStr Gentle';
}

/// Formats a manual A/V sync offset in milliseconds (e.g. `+50 ms`, `-25 ms`).
String formatAvSyncOffset(int offsetMs) {
  if (offsetMs > 0) return '+$offsetMs ms';
  return '$offsetMs ms';
}

/// Formats a lyrics timing offset in milliseconds (e.g. `+200 ms`, `0 ms`, `-300 ms`).
String formatLyricsTimingOffset(int offsetMs) {
  if (offsetMs > 0) return '+$offsetMs ms';
  return '$offsetMs ms';
}

/// Formats a soundboard SFX volume (`0.0`..`1.0`) for TV UI.
String formatSoundboardVolume(double vol) {
  final double clamped = vol.clamp(0.0, 1.0);
  if (clamped <= 0.005) return 'Muted';
  return '${(clamped * 100).round()}%';
}

/// Formats a maximum guest queue length (`0` = `Unlimited`).
String formatMaxQueueLength(int maxLen) =>
    maxLen <= 0 ? 'Unlimited' : '$maxLen songs';

/// Formats a duration in seconds as `MM:SS` or `H:MM:SS`.
String formatDurationSec(int seconds) {
  if (seconds <= 0) return '00:00';
  final int hours = seconds ~/ 3600;
  final int minutes = (seconds % 3600) ~/ 60;
  final int secs = seconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
}

/// Formats a duration in milliseconds as `MM:SS` or `H:MM:SS`.
String formatDurationMs(int ms) {
  if (ms <= 0) return '00:00';
  return formatDurationSec(ms ~/ 1000);
}
