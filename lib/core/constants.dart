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
const Duration kHudAutoHideDuration = Duration(seconds: 5);
const Duration kToastDuration = Duration(milliseconds: 1400);
const Duration kDoubleBackExitWindow = Duration(seconds: 2);
const Duration kLongPressRightThreshold = Duration(milliseconds: 450);

/// DSP bounds enforced in both Dart and Kotlin.
const int kMinSemitones = -6;
const int kMaxSemitones = 6;
const double kMinTempo = 0.75;
const double kMaxTempo = 1.25;
const double kTempoStep = 0.05;

/// Solid and alpha-blended TV color tokens (no BackdropFilter / Opacity layers).
const Color kStageBackground = Color(0xFF0D1117);
const Color kHudSurface = Color(0xE60D1117);
const Color kHudSurfaceElevated = Color(0xF0161B22);
const Color kCornerBadgeSurface = Color(0x990D1117);
const Color kModalBackdrop = Color(0xEB0D1117);
const Color kHudBorder = Color(0xFF30363D);
const Color kFocusCyan = Color(0xFF00E5FF);
const Color kFocusSurface = Color(0xFF102A36);
const Color kSelectedSurface = Color(0xFF163240);
const Color kSelectedBorder = Color(0xFF00A7BD);
const Color kStatusGreen = Color(0xFF3FB950);
const Color kStatusAmber = Color(0xFFD29922);
const Color kStatusRed = Color(0xFFF85149);
const Color kTextPrimary = Color(0xFFF0F6FC);
const Color kTextMuted = Color(0xFF8B949E);

/// Formats a semitone transposition offset for TV HUD displays.
String formatSemitones(int semitones) {
  if (semitones > 0) return '+$semitones st';
  return '$semitones st';
}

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
