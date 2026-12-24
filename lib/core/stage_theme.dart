import 'package:flutter/material.dart';

import 'constants.dart';

/// Supported StageCast TV color themes.
enum StageThemeId {
  midnightLounge(
    key: 'midnight_lounge',
    label: 'Midnight Lounge',
    subtitle: 'Deep navy & electric cyan',
    swatchBg: Color(0xFF03050A),
    swatchAccent: Color(0xFF00E5FF),
    swatchSecondary: Color(0xFF9D4EDD),
  ),
  goldenStage(
    key: 'golden_stage',
    label: 'Golden Stage',
    subtitle: 'Velvet charcoal & warm gold',
    swatchBg: Color(0xFF060403),
    swatchAccent: Color(0xFFFFB703),
    swatchSecondary: Color(0xFFFB8500),
  ),
  neonClub(
    key: 'neon_club',
    label: 'Neon Club',
    subtitle: 'Obsidian indigo & magenta',
    swatchBg: Color(0xFF030208),
    swatchAccent: Color(0xFFFF2E93),
    swatchSecondary: Color(0xFF00E5FF),
  ),
  daylightStudio(
    key: 'daylight_studio',
    label: 'Daylight Studio',
    subtitle: 'High-contrast light slate',
    swatchBg: Color(0xFFCBD5E1),
    swatchAccent: Color(0xFF0066CC),
    swatchSecondary: Color(0xFF0F172A),
  );

  const StageThemeId({
    required this.key,
    required this.label,
    required this.subtitle,
    required this.swatchBg,
    required this.swatchAccent,
    required this.swatchSecondary,
  });

  final String key;
  final String label;
  final String subtitle;
  final Color swatchBg;
  final Color swatchAccent;
  final Color swatchSecondary;

  static StageThemeId fromKey(String? raw) {
    final String normalized = raw?.trim().toLowerCase() ?? '';
    for (final StageThemeId id in StageThemeId.values) {
      if (id.key == normalized || id.name.toLowerCase() == normalized) {
        return id;
      }
    }
    return StageThemeId.midnightLounge;
  }
}

/// Semantic color tokens exposed via `ThemeExtension` so all TV overlays
/// update live without `BackdropFilter` or `Opacity` layers.
@immutable
class StageTheme extends ThemeExtension<StageTheme> {
  const StageTheme({
    required this.id,
    required this.brightness,
    required this.stageBackground,
    required this.stageSurface,
    required this.stageSurfaceElevated,
    required this.hudSurface,
    required this.hudSurfaceElevated,
    required this.cornerBadgeSurface,
    required this.modalBackdrop,
    required this.hudBorder,
    required this.hudBorderStrong,
    required this.focusAccent,
    required this.onFocusAccent,
    required this.focusSurface,
    required this.selectedSurface,
    required this.selectedBorder,
    required this.adjustingSurface,
    required this.subtleButtonSurface,
    required this.dangerSurface,
    required this.dangerFocusedSurface,
    required this.dangerBorder,
    required this.progressTrackColor,
    required this.meterInactiveColor,
    required this.thumbnailFallbackColor,
    required this.ambientPrimaryGlow,
    required this.ambientMidStop,
    required this.ambientSecondaryGlow,
    required this.heroCardGradientStart,
    required this.heroCardGradientEnd,
    required this.logoGradientStart,
    required this.logoGradientEnd,
    required this.accentSecondary,
    required this.accentTertiary,
    required this.statusGreen,
    required this.statusAmber,
    required this.statusRed,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.lyricsOverlayBg,
    required this.lyricsActiveColor,
    required this.lyricsUnsungColor,
    required this.lyricsNextColor,
  });

  final StageThemeId id;
  final Brightness brightness;
  final Color stageBackground;
  final Color stageSurface;
  final Color stageSurfaceElevated;
  final Color hudSurface;
  final Color hudSurfaceElevated;
  final Color cornerBadgeSurface;
  final Color modalBackdrop;
  final Color hudBorder;
  final Color hudBorderStrong;
  final Color focusAccent;
  final Color onFocusAccent;
  final Color focusSurface;
  final Color selectedSurface;
  final Color selectedBorder;
  final Color adjustingSurface;
  final Color subtleButtonSurface;
  final Color dangerSurface;
  final Color dangerFocusedSurface;
  final Color dangerBorder;
  final Color progressTrackColor;
  final Color meterInactiveColor;
  final Color thumbnailFallbackColor;
  final Color ambientPrimaryGlow;
  final Color ambientMidStop;
  final Color ambientSecondaryGlow;
  final Color heroCardGradientStart;
  final Color heroCardGradientEnd;
  final Color logoGradientStart;
  final Color logoGradientEnd;
  final Color accentSecondary;
  final Color accentTertiary;
  final Color statusGreen;
  final Color statusAmber;
  final Color statusRed;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color lyricsOverlayBg;
  final Color lyricsActiveColor;
  final Color lyricsUnsungColor;
  final Color lyricsNextColor;

  /// Default palette matching `lib/core/constants.dart` pixel-for-pixel.
  static const StageTheme midnightLounge = StageTheme(
    id: StageThemeId.midnightLounge,
    brightness: Brightness.dark,
    stageBackground: kStageBackground,
    stageSurface: kStageSurface,
    stageSurfaceElevated: kStageSurfaceElevated,
    hudSurface: kHudSurface,
    hudSurfaceElevated: kHudSurfaceElevated,
    cornerBadgeSurface: kCornerBadgeSurface,
    modalBackdrop: kModalBackdrop,
    hudBorder: kHudBorder,
    hudBorderStrong: kHudBorderStrong,
    focusAccent: kFocusCyan,
    onFocusAccent: Color(0xFF05131A),
    focusSurface: kFocusSurface,
    selectedSurface: kSelectedSurface,
    selectedBorder: kSelectedBorder,
    adjustingSurface: Color(0xFF103F54),
    subtleButtonSurface: Color(0x14FFFFFF),
    dangerSurface: Color(0x33F85149),
    dangerFocusedSurface: Color(0xFF3A151B),
    dangerBorder: Color(0x88F85149),
    progressTrackColor: Color(0xFF1E293B),
    meterInactiveColor: Color(0xFF232E44),
    thumbnailFallbackColor: Color(0xFF1E293B),
    ambientPrimaryGlow: Color(0xFF091322),
    ambientMidStop: Color(0xFF050811),
    ambientSecondaryGlow: Color(0x1C9D4EDD),
    heroCardGradientStart: Color(0xF2151E31),
    heroCardGradientEnd: Color(0xF2101624),
    logoGradientStart: Color(0xFF0E384A),
    logoGradientEnd: Color(0xFF281845),
    accentSecondary: kStageViolet,
    accentTertiary: kStageMagenta,
    statusGreen: kStatusGreen,
    statusAmber: kStatusAmber,
    statusRed: kStatusRed,
    textPrimary: kTextPrimary,
    textSecondary: kTextSecondary,
    textMuted: kTextMuted,
    lyricsOverlayBg: kLyricsOverlayBg,
    lyricsActiveColor: kLyricsActiveColor,
    lyricsUnsungColor: kLyricsUnsungColor,
    lyricsNextColor: kLyricsNextColor,
  );

  /// Warm velvet charcoal and gold stage palette.
  static const StageTheme goldenStage = StageTheme(
    id: StageThemeId.goldenStage,
    brightness: Brightness.dark,
    stageBackground: Color(0xFF060403),
    stageSurface: Color(0xFF1A140F),
    stageSurfaceElevated: Color(0xFF241C14),
    hudSurface: Color(0xE6140F0A),
    hudSurfaceElevated: Color(0xF21E1710),
    cornerBadgeSurface: Color(0xB3140F0A),
    modalBackdrop: Color(0xF2060403),
    hudBorder: Color(0x28FFE8C2),
    hudBorderStrong: Color(0x45FFE8C2),
    focusAccent: Color(0xFFFFB703),
    onFocusAccent: Color(0xFF181002),
    focusSurface: Color(0xFF3A2A0A),
    selectedSurface: Color(0xFF30230D),
    selectedBorder: Color(0xFFD99B00),
    adjustingSurface: Color(0xFF4A350A),
    subtleButtonSurface: Color(0x14FFE8C2),
    dangerSurface: Color(0x33E63946),
    dangerFocusedSurface: Color(0xFF3F161A),
    dangerBorder: Color(0x88E63946),
    progressTrackColor: Color(0xFF33281D),
    meterInactiveColor: Color(0xFF382C20),
    thumbnailFallbackColor: Color(0xFF2C2219),
    ambientPrimaryGlow: Color(0xFF160E05),
    ambientMidStop: Color(0xFF0A0704),
    ambientSecondaryGlow: Color(0x1CFB8500),
    heroCardGradientStart: Color(0xF2241B12),
    heroCardGradientEnd: Color(0xF217120C),
    logoGradientStart: Color(0xFF4A320A),
    logoGradientEnd: Color(0xFF3B1A12),
    accentSecondary: Color(0xFFFB8500),
    accentTertiary: Color(0xFFE63946),
    statusGreen: Color(0xFF4ADE80),
    statusAmber: Color(0xFFFFB703),
    statusRed: Color(0xFFF87171),
    textPrimary: Color(0xFFFFF8EC),
    textSecondary: Color(0xFFD9CBB5),
    textMuted: Color(0xFFA3937D),
    lyricsOverlayBg: kLyricsOverlayBg,
    lyricsActiveColor: Color(0xFFFFD166),
    lyricsUnsungColor: Color(0xD9FFF8EC),
    lyricsNextColor: Color(0xFFE5D7C1),
  );

  /// Deep obsidian indigo and electric magenta club palette.
  static const StageTheme neonClub = StageTheme(
    id: StageThemeId.neonClub,
    brightness: Brightness.dark,
    stageBackground: Color(0xFF030208),
    stageSurface: Color(0xFF140E24),
    stageSurfaceElevated: Color(0xFF1E1636),
    hudSurface: Color(0xE60D091A),
    hudSurfaceElevated: Color(0xF217102B),
    cornerBadgeSurface: Color(0xB30D091A),
    modalBackdrop: Color(0xF2030208),
    hudBorder: Color(0x2CF3D9FF),
    hudBorderStrong: Color(0x4AF3D9FF),
    focusAccent: Color(0xFFFF2E93),
    onFocusAccent: Color(0xFFFFFFFF),
    focusSurface: Color(0xFF3E1230),
    selectedSurface: Color(0xFF311333),
    selectedBorder: Color(0xFFD81B7A),
    adjustingSurface: Color(0xFF51173E),
    subtleButtonSurface: Color(0x16F3D9FF),
    dangerSurface: Color(0x33FF4D6D),
    dangerFocusedSurface: Color(0xFF421420),
    dangerBorder: Color(0x88FF4D6D),
    progressTrackColor: Color(0xFF2B204A),
    meterInactiveColor: Color(0xFF302452),
    thumbnailFallbackColor: Color(0xFF251B40),
    ambientPrimaryGlow: Color(0xFF14071C),
    ambientMidStop: Color(0xFF070410),
    ambientSecondaryGlow: Color(0x1A00E5FF),
    heroCardGradientStart: Color(0xF220153A),
    heroCardGradientEnd: Color(0xF2130D24),
    logoGradientStart: Color(0xFF4A1236),
    logoGradientEnd: Color(0xFF11354D),
    accentSecondary: Color(0xFF00E5FF),
    accentTertiary: Color(0xFFA855F7),
    statusGreen: Color(0xFF34D399),
    statusAmber: Color(0xFFFBBF24),
    statusRed: Color(0xFFFF4D6D),
    textPrimary: Color(0xFFF9F4FF),
    textSecondary: Color(0xFFD1C4E9),
    textMuted: Color(0xFF9B8BB8),
    lyricsOverlayBg: kLyricsOverlayBg,
    lyricsActiveColor: Color(0xFFFF70B8),
    lyricsUnsungColor: Color(0xD9F9F4FF),
    lyricsNextColor: Color(0xFFDDD2F0),
  );

  /// High-contrast light slate palette for brightly lit rooms.
  /// Video lyrics overlay remains dark `#B3000000` for guaranteed contrast.
  static const StageTheme daylightStudio = StageTheme(
    id: StageThemeId.daylightStudio,
    brightness: Brightness.light,
    stageBackground: Color(0xFFCBD5E1),
    stageSurface: Color(0xFFFFFFFF),
    stageSurfaceElevated: Color(0xFFE2E8F0),
    hudSurface: Color(0xF2FFFFFF),
    hudSurfaceElevated: Color(0xFAFFFFFF),
    cornerBadgeSurface: Color(0xE6FFFFFF),
    modalBackdrop: Color(0xF2CBD5E1),
    hudBorder: Color(0x330F172A),
    hudBorderStrong: Color(0x550F172A),
    focusAccent: Color(0xFF0066CC),
    onFocusAccent: Color(0xFFFFFFFF),
    focusSurface: Color(0xFFE6F0FA),
    selectedSurface: Color(0xFFDBEAFE),
    selectedBorder: Color(0xFF0055AA),
    adjustingSurface: Color(0xFFBFDBFE),
    subtleButtonSurface: Color(0xDDE2E8F0),
    dangerSurface: Color(0x22DC2626),
    dangerFocusedSurface: Color(0xFFFEE2E2),
    dangerBorder: Color(0x99DC2626),
    progressTrackColor: Color(0xFFCBD5E1),
    meterInactiveColor: Color(0xFFCBD5E1),
    thumbnailFallbackColor: Color(0xFFCBD5E1),
    ambientPrimaryGlow: Color(0xFFB8CBE0),
    ambientMidStop: Color(0xFFC3D0DF),
    ambientSecondaryGlow: Color(0x1C0066CC),
    heroCardGradientStart: Color(0xFAFFFFFF),
    heroCardGradientEnd: Color(0xFAF1F5F9),
    logoGradientStart: Color(0xFFDBEAFE),
    logoGradientEnd: Color(0xFFE0E7FF),
    accentSecondary: Color(0xFF6D28D9),
    accentTertiary: Color(0xFFDB2777),
    statusGreen: Color(0xFF15803D),
    statusAmber: Color(0xFFB45309),
    statusRed: Color(0xFFDC2626),
    textPrimary: Color(0xFF0F172A),
    textSecondary: Color(0xFF334155),
    textMuted: Color(0xFF475569),
    lyricsOverlayBg: kLyricsOverlayBg,
    lyricsActiveColor: Color(0xFFFFD54F),
    lyricsUnsungColor: Color(0xE0FFFFFF),
    lyricsNextColor: Color(0xFFE2E8F0),
  );

  static StageTheme fromId(StageThemeId id) {
    return switch (id) {
      StageThemeId.midnightLounge => midnightLounge,
      StageThemeId.goldenStage => goldenStage,
      StageThemeId.neonClub => neonClub,
      StageThemeId.daylightStudio => daylightStudio,
    };
  }

  static StageTheme of(BuildContext context) {
    return Theme.of(context).extension<StageTheme>() ?? midnightLounge;
  }

  static final Map<StageThemeId, ThemeData> _presetThemeDataCache =
      <StageThemeId, ThemeData>{};

  ThemeData toThemeData() {
    if (identical(this, fromId(id))) {
      return _presetThemeDataCache.putIfAbsent(id, _buildThemeData);
    }
    return _buildThemeData();
  }

  ThemeData _buildThemeData() {
    final ThemeData base = brightness == Brightness.light
        ? ThemeData.light(useMaterial3: true)
        : ThemeData.dark(useMaterial3: true);
    final ColorScheme scheme = brightness == Brightness.light
        ? ColorScheme.light(
            primary: focusAccent,
            onPrimary: onFocusAccent,
            secondary: accentSecondary,
            surface: hudSurfaceElevated,
            onSurface: textPrimary,
          )
        : ColorScheme.dark(
            primary: focusAccent,
            onPrimary: onFocusAccent,
            secondary: focusAccent,
            surface: hudSurfaceElevated,
            onSurface: textPrimary,
          );
    return base.copyWith(
      scaffoldBackgroundColor: stageBackground,
      colorScheme: scheme,
      extensions: <ThemeExtension<dynamic>>[this],
    );
  }

  @override
  StageTheme copyWith({
    StageThemeId? id,
    Brightness? brightness,
    Color? stageBackground,
    Color? stageSurface,
    Color? stageSurfaceElevated,
    Color? hudSurface,
    Color? hudSurfaceElevated,
    Color? cornerBadgeSurface,
    Color? modalBackdrop,
    Color? hudBorder,
    Color? hudBorderStrong,
    Color? focusAccent,
    Color? onFocusAccent,
    Color? focusSurface,
    Color? selectedSurface,
    Color? selectedBorder,
    Color? adjustingSurface,
    Color? subtleButtonSurface,
    Color? dangerSurface,
    Color? dangerFocusedSurface,
    Color? dangerBorder,
    Color? progressTrackColor,
    Color? meterInactiveColor,
    Color? thumbnailFallbackColor,
    Color? ambientPrimaryGlow,
    Color? ambientMidStop,
    Color? ambientSecondaryGlow,
    Color? heroCardGradientStart,
    Color? heroCardGradientEnd,
    Color? logoGradientStart,
    Color? logoGradientEnd,
    Color? accentSecondary,
    Color? accentTertiary,
    Color? statusGreen,
    Color? statusAmber,
    Color? statusRed,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? lyricsOverlayBg,
    Color? lyricsActiveColor,
    Color? lyricsUnsungColor,
    Color? lyricsNextColor,
  }) {
    return StageTheme(
      id: id ?? this.id,
      brightness: brightness ?? this.brightness,
      stageBackground: stageBackground ?? this.stageBackground,
      stageSurface: stageSurface ?? this.stageSurface,
      stageSurfaceElevated: stageSurfaceElevated ?? this.stageSurfaceElevated,
      hudSurface: hudSurface ?? this.hudSurface,
      hudSurfaceElevated: hudSurfaceElevated ?? this.hudSurfaceElevated,
      cornerBadgeSurface: cornerBadgeSurface ?? this.cornerBadgeSurface,
      modalBackdrop: modalBackdrop ?? this.modalBackdrop,
      hudBorder: hudBorder ?? this.hudBorder,
      hudBorderStrong: hudBorderStrong ?? this.hudBorderStrong,
      focusAccent: focusAccent ?? this.focusAccent,
      onFocusAccent: onFocusAccent ?? this.onFocusAccent,
      focusSurface: focusSurface ?? this.focusSurface,
      selectedSurface: selectedSurface ?? this.selectedSurface,
      selectedBorder: selectedBorder ?? this.selectedBorder,
      adjustingSurface: adjustingSurface ?? this.adjustingSurface,
      subtleButtonSurface: subtleButtonSurface ?? this.subtleButtonSurface,
      dangerSurface: dangerSurface ?? this.dangerSurface,
      dangerFocusedSurface: dangerFocusedSurface ?? this.dangerFocusedSurface,
      dangerBorder: dangerBorder ?? this.dangerBorder,
      progressTrackColor: progressTrackColor ?? this.progressTrackColor,
      meterInactiveColor: meterInactiveColor ?? this.meterInactiveColor,
      thumbnailFallbackColor:
          thumbnailFallbackColor ?? this.thumbnailFallbackColor,
      ambientPrimaryGlow: ambientPrimaryGlow ?? this.ambientPrimaryGlow,
      ambientMidStop: ambientMidStop ?? this.ambientMidStop,
      ambientSecondaryGlow: ambientSecondaryGlow ?? this.ambientSecondaryGlow,
      heroCardGradientStart:
          heroCardGradientStart ?? this.heroCardGradientStart,
      heroCardGradientEnd: heroCardGradientEnd ?? this.heroCardGradientEnd,
      logoGradientStart: logoGradientStart ?? this.logoGradientStart,
      logoGradientEnd: logoGradientEnd ?? this.logoGradientEnd,
      accentSecondary: accentSecondary ?? this.accentSecondary,
      accentTertiary: accentTertiary ?? this.accentTertiary,
      statusGreen: statusGreen ?? this.statusGreen,
      statusAmber: statusAmber ?? this.statusAmber,
      statusRed: statusRed ?? this.statusRed,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      lyricsOverlayBg: lyricsOverlayBg ?? this.lyricsOverlayBg,
      lyricsActiveColor: lyricsActiveColor ?? this.lyricsActiveColor,
      lyricsUnsungColor: lyricsUnsungColor ?? this.lyricsUnsungColor,
      lyricsNextColor: lyricsNextColor ?? this.lyricsNextColor,
    );
  }

  @override
  StageTheme lerp(covariant ThemeExtension<StageTheme>? other, double t) {
    if (other is! StageTheme) return this;
    return StageTheme(
      id: t < 0.5 ? id : other.id,
      brightness: t < 0.5 ? brightness : other.brightness,
      stageBackground: Color.lerp(stageBackground, other.stageBackground, t)!,
      stageSurface: Color.lerp(stageSurface, other.stageSurface, t)!,
      stageSurfaceElevated:
          Color.lerp(stageSurfaceElevated, other.stageSurfaceElevated, t)!,
      hudSurface: Color.lerp(hudSurface, other.hudSurface, t)!,
      hudSurfaceElevated:
          Color.lerp(hudSurfaceElevated, other.hudSurfaceElevated, t)!,
      cornerBadgeSurface:
          Color.lerp(cornerBadgeSurface, other.cornerBadgeSurface, t)!,
      modalBackdrop: Color.lerp(modalBackdrop, other.modalBackdrop, t)!,
      hudBorder: Color.lerp(hudBorder, other.hudBorder, t)!,
      hudBorderStrong: Color.lerp(hudBorderStrong, other.hudBorderStrong, t)!,
      focusAccent: Color.lerp(focusAccent, other.focusAccent, t)!,
      onFocusAccent: Color.lerp(onFocusAccent, other.onFocusAccent, t)!,
      focusSurface: Color.lerp(focusSurface, other.focusSurface, t)!,
      selectedSurface: Color.lerp(selectedSurface, other.selectedSurface, t)!,
      selectedBorder: Color.lerp(selectedBorder, other.selectedBorder, t)!,
      adjustingSurface:
          Color.lerp(adjustingSurface, other.adjustingSurface, t)!,
      subtleButtonSurface:
          Color.lerp(subtleButtonSurface, other.subtleButtonSurface, t)!,
      dangerSurface: Color.lerp(dangerSurface, other.dangerSurface, t)!,
      dangerFocusedSurface:
          Color.lerp(dangerFocusedSurface, other.dangerFocusedSurface, t)!,
      dangerBorder: Color.lerp(dangerBorder, other.dangerBorder, t)!,
      progressTrackColor:
          Color.lerp(progressTrackColor, other.progressTrackColor, t)!,
      meterInactiveColor:
          Color.lerp(meterInactiveColor, other.meterInactiveColor, t)!,
      thumbnailFallbackColor:
          Color.lerp(thumbnailFallbackColor, other.thumbnailFallbackColor, t)!,
      ambientPrimaryGlow:
          Color.lerp(ambientPrimaryGlow, other.ambientPrimaryGlow, t)!,
      ambientMidStop: Color.lerp(ambientMidStop, other.ambientMidStop, t)!,
      ambientSecondaryGlow:
          Color.lerp(ambientSecondaryGlow, other.ambientSecondaryGlow, t)!,
      heroCardGradientStart:
          Color.lerp(heroCardGradientStart, other.heroCardGradientStart, t)!,
      heroCardGradientEnd:
          Color.lerp(heroCardGradientEnd, other.heroCardGradientEnd, t)!,
      logoGradientStart:
          Color.lerp(logoGradientStart, other.logoGradientStart, t)!,
      logoGradientEnd: Color.lerp(logoGradientEnd, other.logoGradientEnd, t)!,
      accentSecondary: Color.lerp(accentSecondary, other.accentSecondary, t)!,
      accentTertiary: Color.lerp(accentTertiary, other.accentTertiary, t)!,
      statusGreen: Color.lerp(statusGreen, other.statusGreen, t)!,
      statusAmber: Color.lerp(statusAmber, other.statusAmber, t)!,
      statusRed: Color.lerp(statusRed, other.statusRed, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      lyricsOverlayBg: Color.lerp(lyricsOverlayBg, other.lyricsOverlayBg, t)!,
      lyricsActiveColor:
          Color.lerp(lyricsActiveColor, other.lyricsActiveColor, t)!,
      lyricsUnsungColor:
          Color.lerp(lyricsUnsungColor, other.lyricsUnsungColor, t)!,
      lyricsNextColor: Color.lerp(lyricsNextColor, other.lyricsNextColor, t)!,
    );
  }
}
