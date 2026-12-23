import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/core/constants.dart';
import 'package:stagecast/core/stage_theme.dart';
import 'package:stagecast/features/settings/app_settings.dart';
import 'package:stagecast/features/settings/settings_controller.dart';
import 'package:stagecast/features/settings/settings_storage.dart';

void main() {
  test('AppSettings.defaults match hardware & spec invariants', () {
    const AppSettings defaults = AppSettings.defaults;
    expect(defaults.themeId, equals(StageThemeId.midnightLounge));
    expect(defaults.uiScale, equals(1.0));
    expect(defaults.lyricsTextScale, equals(1.0));
    expect(defaults.lyricsHighlightMode, equals(LyricsHighlightMode.sweep));
    expect(defaults.hudAutoHideSeconds, equals(3));
    expect(defaults.hudAutoHideDuration, equals(const Duration(seconds: 3)));
    expect(defaults.remoteServerEnabled, isTrue);
    expect(defaults.remoteServerPort, equals(kRemoteServerPort));
    expect(defaults.showCornerQrBadge, isTrue);
    expect(defaults.defaultKaraokeSearch, isTrue);
    expect(defaults.smartOutroSkipEnabled, isTrue);
    expect(defaults.preloadNextTrackEnabled, isTrue);
    expect(defaults.defaultAvSyncOffsetMs, equals(0));
    expect(defaults.vocalBandGamma, equals(kDefaultVocalBandGamma));
    expect(defaults.keepScreenAwake, isTrue);
  });

  test('toJson / fromJson round-trips all fields accurately', () {
    const AppSettings custom = AppSettings(
      themeId: StageThemeId.daylightStudio,
      uiScale: 1.20,
      lyricsTextScale: 1.30,
      lyricsHighlightMode: LyricsHighlightMode.word,
      hudAutoHideSeconds: 0,
      remoteServerEnabled: false,
      remoteServerPort: 8888,
      showCornerQrBadge: false,
      defaultKaraokeSearch: false,
      smartOutroSkipEnabled: false,
      preloadNextTrackEnabled: false,
      defaultAvSyncOffsetMs: -75,
      vocalBandGamma: 1.1,
      keepScreenAwake: false,
    );

    final AppSettings restored = AppSettings.fromJson(custom.toJson());
    expect(restored, equals(custom));
    expect(restored.hudAutoHideDuration, isNull);
    expect(restored.theme.brightness, equals(StageTheme.daylightStudio.brightness));
  });

  test('fromJson safely clamps and snaps invalid or out-of-range values', () {
    final AppSettings restored = AppSettings.fromJson(<String, Object?>{
      'themeId': 'unknown_theme',
      'uiScale': 9.5,
      'lyricsTextScale': 0.2,
      'lyricsHighlightMode': 'invalid_mode',
      'hudAutoHideSeconds': 999,
      'remoteServerEnabled': 'yes',
      'remoteServerPort': 1234,
      'showCornerQrBadge': null,
      'defaultKaraokeSearch': 1,
      'smartOutroSkipEnabled': 'false',
      'preloadNextTrackEnabled': false,
      'defaultAvSyncOffsetMs': 312,
      'vocalBandGamma': 9.9,
      'keepScreenAwake': 'no',
    });

    expect(restored.themeId, equals(StageThemeId.midnightLounge));
    expect(restored.uiScale, equals(1.20));
    expect(restored.lyricsTextScale, equals(0.85));
    expect(restored.lyricsHighlightMode, equals(LyricsHighlightMode.sweep));
    expect(restored.hudAutoHideSeconds, equals(3));
    expect(restored.remoteServerEnabled, isTrue);
    expect(restored.remoteServerPort, equals(8080));
    expect(restored.showCornerQrBadge, isTrue);
    expect(restored.defaultKaraokeSearch, isTrue);
    expect(restored.smartOutroSkipEnabled, isTrue);
    expect(restored.preloadNextTrackEnabled, isFalse);
    expect(restored.defaultAvSyncOffsetMs, equals(250));
    expect(restored.vocalBandGamma, equals(1.8));
    expect(restored.keepScreenAwake, isTrue);
    expect(clampAndRoundVocalBandGamma(0.2), equals(1.0));
    expect(clampAndRoundVocalBandGamma(1.26), equals(1.3));
    expect(clampAndRoundVocalBandGamma(double.nan), equals(kDefaultVocalBandGamma));
  });

  test('SettingsController persists updates via MemorySettingsStorage', () async {
    final MemorySettingsStorage storage = MemorySettingsStorage();
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        settingsStorageProvider.overrideWithValue(storage),
      ],
    );
    addTearDown(container.dispose);

    final SettingsController controller =
        container.read(appSettingsProvider.notifier);

    await controller.setTheme(StageThemeId.goldenStage);
    await controller.stepUiScale(1);
    await controller.stepLyricsTextScale(1);
    await controller.stepLyricsHighlightMode(1);
    await controller.setHudAutoHideSeconds(0);
    await controller.setPreloadNextTrackEnabled(false);
    await controller.setVocalBandGamma(1.2, syncPlayer: false);

    expect(storage.snapshot, isNotNull);
    final ProviderContainer fresh = ProviderContainer(
      overrides: <Override>[
        settingsStorageProvider.overrideWithValue(storage),
      ],
    );
    addTearDown(fresh.dispose);

    await fresh.read(appSettingsProvider.notifier).hydrate();
    final AppSettings hydrated = fresh.read(appSettingsProvider);
    expect(hydrated.themeId, equals(StageThemeId.goldenStage));
    expect(hydrated.uiScale, equals(1.10));
    expect(hydrated.lyricsTextScale, equals(1.15));
    expect(hydrated.lyricsHighlightMode, equals(LyricsHighlightMode.word));
    expect(hydrated.hudAutoHideSeconds, equals(0));
    expect(hydrated.preloadNextTrackEnabled, isFalse);
    expect(hydrated.vocalBandGamma, equals(1.2));
  });
}
