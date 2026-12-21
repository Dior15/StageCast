import 'package:flutter/material.dart';

/// Native platform channel and PlatformView identifiers.
const String kPlayerMethodChannel = 'com.stagecast.tv/player';
const String kPlayerEventChannel = 'com.stagecast.tv/player_events';
const String kKaraokeSurfaceViewType = 'com.stagecast.tv/karaoke_surface';

/// 10-foot TV overscan safe-area padding (dp).
const double kOverscanHorizontal = 48.0;
const double kOverscanVertical = 27.0;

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
const Color kHudBorder = Color(0xFF30363D);
const Color kFocusCyan = Color(0xFF00E5FF);
const Color kFocusSurface = Color(0xFF102A36);
const Color kStatusGreen = Color(0xFF3FB950);
const Color kStatusAmber = Color(0xFFD29922);
const Color kStatusRed = Color(0xFFF85149);
const Color kTextPrimary = Color(0xFFF0F6FC);
const Color kTextMuted = Color(0xFF8B949E);
