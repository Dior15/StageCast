import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/core/constants.dart';
import 'package:stagecast/core/stage_theme.dart';
import 'package:stagecast/features/settings/app_settings.dart';
import 'package:stagecast/features/settings/settings_controller.dart';
import 'package:stagecast/features/settings/settings_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('AppSettings.defaults match hardware & spec invariants', () {
    const AppSettings defaults = AppSettings.defaults;
    // Appearance
    expect(defaults.themeId, equals(StageThemeId.midnightLounge));
    expect(defaults.uiScale, equals(1.0));
    expect(defaults.hudAutoHideSeconds, equals(3));
    expect(defaults.hudAutoHideDuration, equals(const Duration(seconds: 3)));
    expect(defaults.reduceAnimations, isFalse);
    expect(defaults.showRemoteHints, isTrue);
    expect(defaults.showHomeRecentPlays, isTrue);
    // Lyrics
    expect(defaults.lyricsTextScale, equals(1.0));
    expect(defaults.lyricsHighlightMode, equals(LyricsHighlightMode.sweep));
    expect(
      defaults.lyricsBackgroundStyle,
      equals(LyricsBackgroundStyle.standard),
    );
    expect(
      defaults.defaultLyricsBehavior,
      equals(DefaultLyricsBehavior.autoSongsOnly),
    );
    expect(defaults.lyricsTimingOffsetMs, equals(0));
    expect(defaults.showLyricsCountdown, isTrue);
    expect(
      defaults.lyricsFallbackMode,
      equals(LyricsFallbackMode.lrclibAndAllCaptions),
    );
    expect(
      defaults.preferredCaptionLanguage,
      equals(CaptionLanguagePref.english),
    );
    // Audio & DSP
    expect(defaults.defaultAvSyncOffsetMs, equals(0));
    expect(defaults.vocalBandGamma, equals(kDefaultVocalBandGamma));
    expect(defaults.defaultVocalCutVolume, equals(kDefaultVocalCutVolume));
    expect(defaults.vocalBassKeepHz, equals(kDefaultVocalBassKeepHz));
    expect(defaults.soundboardVolume, equals(1.0));
    // Playback
    expect(defaults.maxVideoHeight, equals(kMaxVideoHeight));
    expect(defaults.videoResizeMode, equals(VideoResizeMode.fit));
    expect(defaults.seekStepSeconds, equals(kDefaultSeekStepSeconds));
    expect(defaults.quickKeyStepEnabled, isTrue);
    expect(defaults.defaultKaraokeSearch, isTrue);
    expect(defaults.smartOutroSkipEnabled, isTrue);
    expect(defaults.outroCountdownSeconds, equals(kOutroCountdownSeconds));
    expect(
      defaults.outroSilenceSensitivity,
      equals(OutroSilenceSensitivity.balanced),
    );
    expect(defaults.preloadNextTrackEnabled, isTrue);
    expect(defaults.rememberSingerPrefs, isTrue);
    expect(defaults.keepScreenAwake, isTrue);
    // Phone Remote
    expect(defaults.remoteServerEnabled, isTrue);
    expect(defaults.remoteServerPort, equals(kRemoteServerPort));
    expect(defaults.showCornerQrBadge, isTrue);
    expect(defaults.hostPin, isNull);
    expect(defaults.hostLocked, isFalse);
    expect(defaults.allowGuestPlaybackControls, isTrue);
    expect(defaults.allowGuestQueueReorder, isTrue);
    expect(defaults.allowGuestSfx, isTrue);
    expect(defaults.maxGuestQueueLength, equals(0));
  });

  test('toJson / fromJson round-trips all fields accurately', () {
    const AppSettings custom = AppSettings(
      themeId: StageThemeId.daylightStudio,
      uiScale: 1.20,
      hudAutoHideSeconds: 0,
      reduceAnimations: true,
      showRemoteHints: false,
      showHomeRecentPlays: false,
      lyricsTextScale: 1.30,
      lyricsHighlightMode: LyricsHighlightMode.word,
      lyricsBackgroundStyle: LyricsBackgroundStyle.highContrast,
      defaultLyricsBehavior: DefaultLyricsBehavior.alwaysOn,
      lyricsTimingOffsetMs: -300,
      showLyricsCountdown: false,
      lyricsFallbackMode: LyricsFallbackMode.lrclibAndManualCaptions,
      preferredCaptionLanguage: CaptionLanguagePref.japanese,
      defaultAvSyncOffsetMs: -75,
      vocalBandGamma: 1.1,
      defaultVocalCutVolume: 0.20,
      vocalBassKeepHz: 180,
      soundboardVolume: 0.50,
      maxVideoHeight: 720,
      videoResizeMode: VideoResizeMode.fill,
      seekStepSeconds: 15,
      quickKeyStepEnabled: false,
      defaultKaraokeSearch: false,
      smartOutroSkipEnabled: false,
      outroCountdownSeconds: 8,
      outroSilenceSensitivity: OutroSilenceSensitivity.fast,
      preloadNextTrackEnabled: false,
      rememberSingerPrefs: false,
      keepScreenAwake: false,
      remoteServerEnabled: false,
      remoteServerPort: 8888,
      showCornerQrBadge: false,
      hostPin: '4321',
      hostLocked: true,
      allowGuestPlaybackControls: false,
      allowGuestQueueReorder: false,
      allowGuestSfx: false,
      maxGuestQueueLength: 20,
    );

    final AppSettings restored = AppSettings.fromJson(custom.toJson());
    expect(restored, equals(custom));
    expect(restored.hashCode, equals(custom.hashCode));
    expect(restored.hudAutoHideDuration, isNull);
    expect(
      restored.theme.brightness,
      equals(StageTheme.daylightStudio.brightness),
    );
  });

  test('fromJson is backward-compatible with minimal legacy JSON', () {
    final AppSettings restored = AppSettings.fromJson(const <String, Object?>{
      'themeId': 'golden_stage',
      'uiScale': 1.10,
    });
    expect(restored.themeId, equals(StageThemeId.goldenStage));
    expect(restored.uiScale, equals(1.10));
    expect(restored.lyricsBackgroundStyle, equals(LyricsBackgroundStyle.standard));
    expect(restored.maxVideoHeight, equals(kMaxVideoHeight));
    expect(restored.vocalBassKeepHz, equals(kDefaultVocalBassKeepHz));
    expect(restored.hostLocked, isFalse);
    expect(restored.allowGuestSfx, isTrue);
  });

  test('fromJson safely clamps and snaps invalid or out-of-range values', () {
    final AppSettings restored = AppSettings.fromJson(<String, Object?>{
      'themeId': 'unknown_theme',
      'uiScale': 9.5,
      'lyricsTextScale': 0.2,
      'lyricsHighlightMode': 'invalid_mode',
      'lyricsBackgroundStyle': 'nope',
      'defaultLyricsBehavior': 'nope',
      'lyricsTimingOffsetMs': 9999,
      'lyricsFallbackMode': 'nope',
      'preferredCaptionLanguage': 'xx',
      'hudAutoHideSeconds': 999,
      'remoteServerEnabled': 'yes',
      'remoteServerPort': 1234,
      'showCornerQrBadge': null,
      'defaultKaraokeSearch': 1,
      'smartOutroSkipEnabled': 'false',
      'outroCountdownSeconds': 99,
      'outroSilenceSensitivity': 'nope',
      'preloadNextTrackEnabled': false,
      'defaultAvSyncOffsetMs': 312,
      'vocalBandGamma': 9.9,
      'defaultVocalCutVolume': 0.99,
      'vocalBassKeepHz': 999,
      'soundboardVolume': 5.0,
      'maxVideoHeight': 2160,
      'videoResizeMode': 'stretch',
      'seekStepSeconds': 12,
      'hostPin': '12ab',
      'hostLocked': true,
      'maxGuestQueueLength': 77,
      'keepScreenAwake': 'no',
    });

    expect(restored.themeId, equals(StageThemeId.midnightLounge));
    expect(restored.uiScale, equals(1.20));
    expect(restored.lyricsTextScale, equals(0.85));
    expect(restored.lyricsHighlightMode, equals(LyricsHighlightMode.sweep));
    expect(
      restored.lyricsBackgroundStyle,
      equals(LyricsBackgroundStyle.standard),
    );
    expect(
      restored.defaultLyricsBehavior,
      equals(DefaultLyricsBehavior.autoSongsOnly),
    );
    expect(restored.lyricsTimingOffsetMs, equals(kMaxLyricsTimingOffsetMs));
    expect(
      restored.lyricsFallbackMode,
      equals(LyricsFallbackMode.lrclibAndAllCaptions),
    );
    expect(
      restored.preferredCaptionLanguage,
      equals(CaptionLanguagePref.english),
    );
    expect(restored.hudAutoHideSeconds, equals(3));
    expect(restored.remoteServerEnabled, isTrue);
    expect(restored.remoteServerPort, equals(8080));
    expect(restored.showCornerQrBadge, isTrue);
    expect(restored.defaultKaraokeSearch, isTrue);
    expect(restored.smartOutroSkipEnabled, isTrue);
    expect(restored.outroCountdownSeconds, equals(kOutroCountdownSeconds));
    expect(
      restored.outroSilenceSensitivity,
      equals(OutroSilenceSensitivity.balanced),
    );
    expect(restored.preloadNextTrackEnabled, isFalse);
    expect(restored.defaultAvSyncOffsetMs, equals(250));
    expect(restored.vocalBandGamma, equals(1.8));
    expect(restored.defaultVocalCutVolume, equals(kMaxDefaultVocalCutVolume));
    expect(restored.vocalBassKeepHz, equals(kDefaultVocalBassKeepHz));
    expect(restored.soundboardVolume, equals(1.0));
    expect(restored.maxVideoHeight, equals(kMaxVideoHeight));
    expect(restored.videoResizeMode, equals(VideoResizeMode.fit));
    expect(restored.seekStepSeconds, equals(kDefaultSeekStepSeconds));
    expect(restored.hostPin, isNull);
    expect(restored.hostLocked, isFalse);
    expect(restored.maxGuestQueueLength, equals(0));
    expect(restored.keepScreenAwake, isTrue);
    expect(clampAndRoundVocalBandGamma(0.2), equals(1.0));
    expect(clampAndRoundVocalBandGamma(1.26), equals(1.3));
    expect(
      clampAndRoundVocalBandGamma(double.nan),
      equals(kDefaultVocalBandGamma),
    );
    expect(clampAndRoundLyricsTimingOffset(-2550), equals(-2000));
    expect(clampAndRoundLyricsTimingOffset(151), equals(200));
  });

  test('SettingsController persists updates via MemorySettingsStorage',
      () async {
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
    await controller.setReduceAnimations(true);
    await controller.setShowRemoteHints(false);
    await controller.setShowHomeRecentPlays(false);
    await controller.stepLyricsTextScale(1);
    await controller.stepLyricsHighlightMode(1);
    await controller.setLyricsBackgroundStyle(LyricsBackgroundStyle.light);
    await controller.setDefaultLyricsBehavior(DefaultLyricsBehavior.alwaysOn);
    await controller.stepLyricsTimingOffsetMs(200);
    await controller.setShowLyricsCountdown(false);
    await controller
        .setLyricsFallbackMode(LyricsFallbackMode.lrclibAndManualCaptions);
    await controller.setPreferredCaptionLanguage(CaptionLanguagePref.spanish);
    await controller.setHudAutoHideSeconds(0);
    await controller.setPreloadNextTrackEnabled(false);
    await controller.setVocalBandGamma(1.2, syncPlayer: false);
    await controller.setDefaultVocalCutVolume(0.30);
    await controller.setVocalBassKeepHz(180, syncPlayer: false);
    await controller.setSoundboardVolume(0.75, syncPlayer: false);
    await controller.setMaxVideoHeight(720);
    await controller.setVideoResizeMode(VideoResizeMode.fill, syncPlayer: false);
    await controller.setSeekStepSeconds(15);
    await controller.setQuickKeyStepEnabled(false);
    await controller.setOutroCountdownSeconds(10);
    await controller.setOutroSilenceSensitivity(
      OutroSilenceSensitivity.quiet,
      syncPlayer: false,
    );
    await controller.setRememberSingerPrefs(false);
    await controller.syncHostPinState(hostPin: '1234', hostLocked: true);
    await controller.setAllowGuestPlaybackControls(false);
    await controller.setAllowGuestQueueReorder(false);
    await controller.setAllowGuestSfx(false);
    await controller.setMaxGuestQueueLength(10);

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
    expect(hydrated.reduceAnimations, isTrue);
    expect(hydrated.showRemoteHints, isFalse);
    expect(hydrated.showHomeRecentPlays, isFalse);
    expect(hydrated.lyricsTextScale, equals(1.15));
    expect(hydrated.lyricsHighlightMode, equals(LyricsHighlightMode.word));
    expect(hydrated.lyricsBackgroundStyle, equals(LyricsBackgroundStyle.light));
    expect(hydrated.defaultLyricsBehavior, equals(DefaultLyricsBehavior.alwaysOn));
    expect(hydrated.lyricsTimingOffsetMs, equals(200));
    expect(hydrated.showLyricsCountdown, isFalse);
    expect(
      hydrated.lyricsFallbackMode,
      equals(LyricsFallbackMode.lrclibAndManualCaptions),
    );
    expect(
      hydrated.preferredCaptionLanguage,
      equals(CaptionLanguagePref.spanish),
    );
    expect(hydrated.hudAutoHideSeconds, equals(0));
    expect(hydrated.preloadNextTrackEnabled, isFalse);
    expect(hydrated.vocalBandGamma, equals(1.2));
    expect(hydrated.defaultVocalCutVolume, equals(0.30));
    expect(hydrated.vocalBassKeepHz, equals(180));
    expect(hydrated.soundboardVolume, equals(0.75));
    expect(hydrated.maxVideoHeight, equals(720));
    expect(hydrated.videoResizeMode, equals(VideoResizeMode.fill));
    expect(hydrated.seekStepSeconds, equals(15));
    expect(hydrated.quickKeyStepEnabled, isFalse);
    expect(hydrated.outroCountdownSeconds, equals(10));
    expect(
      hydrated.outroSilenceSensitivity,
      equals(OutroSilenceSensitivity.quiet),
    );
    expect(hydrated.rememberSingerPrefs, isFalse);
    expect(hydrated.hostPin, equals('1234'));
    expect(hydrated.hostLocked, isTrue);
    expect(hydrated.allowGuestPlaybackControls, isFalse);
    expect(hydrated.allowGuestQueueReorder, isFalse);
    expect(hydrated.allowGuestSfx, isFalse);
    expect(hydrated.maxGuestQueueLength, equals(10));
  });
}
