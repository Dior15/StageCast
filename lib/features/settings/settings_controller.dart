import 'dart:async';

import 'package:flutter/painting.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
import '../../data/lyrics/lrclib_client.dart';
import '../../data/lyrics/youtube_captions.dart';
import '../../server/local_remote_server.dart';
import '../queue/queue_controller.dart';
import '../search/search_controller.dart';
import 'app_settings.dart';
import 'settings_storage.dart';

final appSettingsProvider =
    NotifierProvider<SettingsController, AppSettings>(SettingsController.new);

/// Manages persisted [AppSettings] and coordinates live side effects such as
/// starting/stopping [LocalRemoteServer], updating wakelock, and syncing DSP/UI.
class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() => AppSettings.defaults;

  Future<void> hydrate() async {
    final SettingsStorage storage = ref.read(settingsStorageProvider);
    final Map<String, Object?>? raw = await storage.load();
    if (raw == null) return;
    state = AppSettings.fromJson(raw);
  }

  Future<void> _persist(AppSettings next) async {
    state = next;
    await ref.read(settingsStorageProvider).save(next.toJson());
  }

  void _clearCaptionCache() {
    final YouTubeCaptionsRepository captions =
        ref.read(youtubeCaptionsRepositoryProvider);
    if (captions is HttpYouTubeCaptionsRepository) {
      captions.clearCache();
    }
  }

  // ---- Appearance ----

  Future<void> setTheme(StageThemeId id) {
    if (state.themeId == id) return Future<void>.value();
    return _persist(state.copyWith(themeId: id));
  }

  Future<void> setUiScale(double scale) {
    final AppSettings next = state.copyWith(uiScale: scale);
    if (next.uiScale == state.uiScale) return Future<void>.value();
    return _persist(next);
  }

  Future<void> stepUiScale(int deltaIndex) {
    final int idx = kUiScalePresets.indexOf(state.uiScale);
    final int baseIdx = idx == -1 ? kUiScalePresets.indexOf(1.0) : idx;
    final int nextIdx =
        (baseIdx + deltaIndex).clamp(0, kUiScalePresets.length - 1);
    return setUiScale(kUiScalePresets[nextIdx]);
  }

  Future<void> setHudAutoHideSeconds(int seconds) {
    final AppSettings next = state.copyWith(hudAutoHideSeconds: seconds);
    if (next.hudAutoHideSeconds == state.hudAutoHideSeconds) {
      return Future<void>.value();
    }
    return _persist(next);
  }

  Future<void> stepHudAutoHide(int deltaIndex) {
    final int idx = kHudAutoHideOptions.indexOf(state.hudAutoHideSeconds);
    final int baseIdx = idx == -1 ? 0 : idx;
    final int nextIdx =
        (baseIdx + deltaIndex).clamp(0, kHudAutoHideOptions.length - 1);
    return setHudAutoHideSeconds(kHudAutoHideOptions[nextIdx]);
  }

  Future<void> setReduceAnimations(bool enabled) {
    if (state.reduceAnimations == enabled) return Future<void>.value();
    return _persist(state.copyWith(reduceAnimations: enabled));
  }

  Future<void> setShowRemoteHints(bool show) {
    if (state.showRemoteHints == show) return Future<void>.value();
    return _persist(state.copyWith(showRemoteHints: show));
  }

  Future<void> setShowHomeRecentPlays(bool show) {
    if (state.showHomeRecentPlays == show) return Future<void>.value();
    return _persist(state.copyWith(showHomeRecentPlays: show));
  }

  // ---- Lyrics ----

  Future<void> setLyricsTextScale(double scale) {
    final AppSettings next = state.copyWith(lyricsTextScale: scale);
    if (next.lyricsTextScale == state.lyricsTextScale) {
      return Future<void>.value();
    }
    return _persist(next);
  }

  Future<void> stepLyricsTextScale(int deltaIndex) {
    final int idx = kLyricsScalePresets.indexOf(state.lyricsTextScale);
    final int baseIdx = idx == -1 ? kLyricsScalePresets.indexOf(1.0) : idx;
    final int nextIdx =
        (baseIdx + deltaIndex).clamp(0, kLyricsScalePresets.length - 1);
    return setLyricsTextScale(kLyricsScalePresets[nextIdx]);
  }

  Future<void> setLyricsHighlightMode(LyricsHighlightMode mode) {
    if (state.lyricsHighlightMode == mode) return Future<void>.value();
    return _persist(state.copyWith(lyricsHighlightMode: mode));
  }

  Future<void> stepLyricsHighlightMode(int deltaIndex) {
    const List<LyricsHighlightMode> modes = LyricsHighlightMode.values;
    final int idx = modes.indexOf(state.lyricsHighlightMode);
    final int baseIdx = idx == -1 ? 0 : idx;
    final int nextIdx = (baseIdx + deltaIndex).clamp(0, modes.length - 1);
    return setLyricsHighlightMode(modes[nextIdx]);
  }

  Future<void> setLyricsBackgroundStyle(LyricsBackgroundStyle style) {
    if (state.lyricsBackgroundStyle == style) return Future<void>.value();
    return _persist(state.copyWith(lyricsBackgroundStyle: style));
  }

  Future<void> stepLyricsBackgroundStyle(int deltaIndex) {
    const List<LyricsBackgroundStyle> styles = LyricsBackgroundStyle.values;
    final int idx = styles.indexOf(state.lyricsBackgroundStyle);
    final int baseIdx = idx == -1 ? 0 : idx;
    final int nextIdx = (baseIdx + deltaIndex).clamp(0, styles.length - 1);
    return setLyricsBackgroundStyle(styles[nextIdx]);
  }

  Future<void> setDefaultLyricsBehavior(DefaultLyricsBehavior behavior) {
    if (state.defaultLyricsBehavior == behavior) return Future<void>.value();
    return _persist(state.copyWith(defaultLyricsBehavior: behavior));
  }

  Future<void> stepDefaultLyricsBehavior(int deltaIndex) {
    const List<DefaultLyricsBehavior> options = DefaultLyricsBehavior.values;
    final int idx = options.indexOf(state.defaultLyricsBehavior);
    final int baseIdx = idx == -1 ? 0 : idx;
    final int nextIdx = (baseIdx + deltaIndex).clamp(0, options.length - 1);
    return setDefaultLyricsBehavior(options[nextIdx]);
  }

  Future<void> setLyricsTimingOffsetMs(int offsetMs) {
    final int clamped = clampAndRoundLyricsTimingOffset(offsetMs);
    if (state.lyricsTimingOffsetMs == clamped) return Future<void>.value();
    return _persist(state.copyWith(lyricsTimingOffsetMs: clamped));
  }

  Future<void> stepLyricsTimingOffsetMs(int deltaMs) {
    return setLyricsTimingOffsetMs(state.lyricsTimingOffsetMs + deltaMs);
  }

  Future<void> setShowLyricsCountdown(bool show) {
    if (state.showLyricsCountdown == show) return Future<void>.value();
    return _persist(state.copyWith(showLyricsCountdown: show));
  }

  Future<void> setLyricsFallbackMode(LyricsFallbackMode mode) async {
    if (state.lyricsFallbackMode == mode) return;
    await _persist(state.copyWith(lyricsFallbackMode: mode));
    _clearCaptionCache();
  }

  Future<void> stepLyricsFallbackMode(int deltaIndex) {
    const List<LyricsFallbackMode> modes = LyricsFallbackMode.values;
    final int idx = modes.indexOf(state.lyricsFallbackMode);
    final int baseIdx = idx == -1 ? 0 : idx;
    final int nextIdx = (baseIdx + deltaIndex).clamp(0, modes.length - 1);
    return setLyricsFallbackMode(modes[nextIdx]);
  }

  Future<void> setPreferredCaptionLanguage(CaptionLanguagePref lang) async {
    if (state.preferredCaptionLanguage == lang) return;
    await _persist(state.copyWith(preferredCaptionLanguage: lang));
    _clearCaptionCache();
  }

  Future<void> stepPreferredCaptionLanguage(int deltaIndex) {
    const List<CaptionLanguagePref> langs = CaptionLanguagePref.values;
    final int idx = langs.indexOf(state.preferredCaptionLanguage);
    final int baseIdx = idx == -1 ? 0 : idx;
    final int nextIdx = (baseIdx + deltaIndex).clamp(0, langs.length - 1);
    return setPreferredCaptionLanguage(langs[nextIdx]);
  }

  // ---- Audio & DSP ----

  Future<void> setDefaultAvSyncOffsetMs(
    int offsetMs, {
    bool syncPlayer = true,
  }) async {
    final int clamped = clampAndRoundAvSync(offsetMs);
    if (state.defaultAvSyncOffsetMs != clamped) {
      await _persist(state.copyWith(defaultAvSyncOffsetMs: clamped));
    }
    if (syncPlayer) {
      await ref
          .read(stageControllerProvider.notifier)
          .setAvSyncOffset(clamped, persistSetting: false);
    }
  }

  Future<void> stepDefaultAvSyncOffsetMs(int deltaMs) {
    return setDefaultAvSyncOffsetMs(state.defaultAvSyncOffsetMs + deltaMs);
  }

  Future<void> setVocalBandGamma(
    double gamma, {
    bool syncPlayer = true,
  }) async {
    final double clamped = clampAndRoundVocalBandGamma(gamma);
    if ((state.vocalBandGamma - clamped).abs() > 0.001) {
      await _persist(state.copyWith(vocalBandGamma: clamped));
    }
    if (syncPlayer) {
      await ref
          .read(stageControllerProvider.notifier)
          .setVocalBandGamma(clamped, persistSetting: false);
    }
  }

  Future<void> stepVocalBandGamma(int deltaSteps) {
    return setVocalBandGamma(
      state.vocalBandGamma + deltaSteps * kVocalBandGammaStep,
    );
  }

  Future<void> setDefaultVocalCutVolume(double volume) {
    final double clamped = clampAndRoundDefaultVocalCutVolume(volume);
    if ((state.defaultVocalCutVolume - clamped).abs() < 0.001) {
      return Future<void>.value();
    }
    return _persist(state.copyWith(defaultVocalCutVolume: clamped));
  }

  Future<void> stepDefaultVocalCutVolume(double delta) {
    return setDefaultVocalCutVolume(state.defaultVocalCutVolume + delta);
  }

  Future<void> setVocalBassKeepHz(
    int hz, {
    bool syncPlayer = true,
  }) async {
    final AppSettings next = state.copyWith(vocalBassKeepHz: hz);
    if (state.vocalBassKeepHz != next.vocalBassKeepHz) {
      await _persist(next);
    }
    if (syncPlayer) {
      await ref
          .read(stageControllerProvider.notifier)
          .setVocalBassKeepHz(next.vocalBassKeepHz);
    }
  }

  Future<void> stepVocalBassKeepHz(int deltaIndex) {
    final int idx = kVocalBassKeepHzOptions.indexOf(state.vocalBassKeepHz);
    final int baseIdx = idx == -1 ? 1 : idx;
    final int nextIdx =
        (baseIdx + deltaIndex).clamp(0, kVocalBassKeepHzOptions.length - 1);
    return setVocalBassKeepHz(kVocalBassKeepHzOptions[nextIdx]);
  }

  Future<void> setSoundboardVolume(
    double volume, {
    bool syncPlayer = true,
  }) async {
    final AppSettings next = state.copyWith(soundboardVolume: volume);
    if ((state.soundboardVolume - next.soundboardVolume).abs() > 0.001) {
      await _persist(next);
    }
    if (syncPlayer) {
      await ref
          .read(stageControllerProvider.notifier)
          .setSoundboardVolume(next.soundboardVolume);
    }
  }

  Future<void> stepSoundboardVolume(int deltaIndex) {
    final int idx = kSoundboardVolumePresets.indexOf(state.soundboardVolume);
    final int baseIdx = idx == -1 ? kSoundboardVolumePresets.length - 1 : idx;
    final int nextIdx =
        (baseIdx + deltaIndex).clamp(0, kSoundboardVolumePresets.length - 1);
    return setSoundboardVolume(kSoundboardVolumePresets[nextIdx]);
  }

  // ---- Playback ----

  Future<void> setMaxVideoHeight(int height) async {
    final AppSettings next = state.copyWith(maxVideoHeight: height);
    if (next.maxVideoHeight == state.maxVideoHeight) return;
    await _persist(next);
    ref.read(stageControllerProvider.notifier).invalidatePreloadedStream();
  }

  Future<void> stepMaxVideoHeight(int deltaIndex) {
    final int idx = kMaxVideoHeightOptions.indexOf(state.maxVideoHeight);
    final int baseIdx = idx == -1 ? kMaxVideoHeightOptions.length - 1 : idx;
    final int nextIdx =
        (baseIdx + deltaIndex).clamp(0, kMaxVideoHeightOptions.length - 1);
    return setMaxVideoHeight(kMaxVideoHeightOptions[nextIdx]);
  }

  Future<void> setVideoResizeMode(
    VideoResizeMode mode, {
    bool syncPlayer = true,
  }) async {
    if (state.videoResizeMode != mode) {
      await _persist(state.copyWith(videoResizeMode: mode));
    }
    if (syncPlayer) {
      await ref.read(stageControllerProvider.notifier).setVideoResizeMode(mode);
    }
  }

  Future<void> stepVideoResizeMode(int deltaIndex) {
    const List<VideoResizeMode> modes = VideoResizeMode.values;
    final int idx = modes.indexOf(state.videoResizeMode);
    final int baseIdx = idx == -1 ? 0 : idx;
    final int nextIdx = (baseIdx + deltaIndex).clamp(0, modes.length - 1);
    return setVideoResizeMode(modes[nextIdx]);
  }

  Future<void> setSeekStepSeconds(int seconds) {
    final AppSettings next = state.copyWith(seekStepSeconds: seconds);
    if (next.seekStepSeconds == state.seekStepSeconds) {
      return Future<void>.value();
    }
    return _persist(next);
  }

  Future<void> stepSeekStepSeconds(int deltaIndex) {
    final int idx = kSeekStepSecondsOptions.indexOf(state.seekStepSeconds);
    final int baseIdx = idx == -1 ? 1 : idx;
    final int nextIdx =
        (baseIdx + deltaIndex).clamp(0, kSeekStepSecondsOptions.length - 1);
    return setSeekStepSeconds(kSeekStepSecondsOptions[nextIdx]);
  }

  Future<void> setQuickKeyStepEnabled(bool enabled) {
    if (state.quickKeyStepEnabled == enabled) return Future<void>.value();
    return _persist(state.copyWith(quickKeyStepEnabled: enabled));
  }

  Future<void> setDefaultKaraokeSearch(bool karaokeOnly) async {
    await _persist(state.copyWith(defaultKaraokeSearch: karaokeOnly));
    ref.read(searchControllerProvider.notifier).setKaraokeOnly(karaokeOnly);
  }

  Future<void> setSmartOutroSkipEnabled(bool enabled) async {
    await _persist(state.copyWith(smartOutroSkipEnabled: enabled));
    if (!enabled) {
      ref.read(stageControllerProvider.notifier).cancelOutroIfDisabled();
    }
  }

  Future<void> setOutroCountdownSeconds(int seconds) {
    final AppSettings next = state.copyWith(outroCountdownSeconds: seconds);
    if (next.outroCountdownSeconds == state.outroCountdownSeconds) {
      return Future<void>.value();
    }
    return _persist(next);
  }

  Future<void> stepOutroCountdownSeconds(int deltaIndex) {
    final int idx =
        kOutroCountdownSecondsOptions.indexOf(state.outroCountdownSeconds);
    final int baseIdx = idx == -1 ? 1 : idx;
    final int nextIdx = (baseIdx + deltaIndex)
        .clamp(0, kOutroCountdownSecondsOptions.length - 1);
    return setOutroCountdownSeconds(kOutroCountdownSecondsOptions[nextIdx]);
  }

  Future<void> setOutroSilenceSensitivity(
    OutroSilenceSensitivity sensitivity, {
    bool syncPlayer = true,
  }) async {
    if (state.outroSilenceSensitivity != sensitivity) {
      await _persist(state.copyWith(outroSilenceSensitivity: sensitivity));
    }
    if (syncPlayer) {
      await ref
          .read(stageControllerProvider.notifier)
          .setSilenceMonitorConfig(sensitivity);
    }
  }

  Future<void> stepOutroSilenceSensitivity(int deltaIndex) {
    const List<OutroSilenceSensitivity> values = OutroSilenceSensitivity.values;
    final int idx = values.indexOf(state.outroSilenceSensitivity);
    final int baseIdx = idx == -1 ? 1 : idx;
    final int nextIdx = (baseIdx + deltaIndex).clamp(0, values.length - 1);
    return setOutroSilenceSensitivity(values[nextIdx]);
  }

  Future<void> setPreloadNextTrackEnabled(bool enabled) {
    return _persist(state.copyWith(preloadNextTrackEnabled: enabled));
  }

  Future<void> setRememberSingerPrefs(bool enabled) {
    if (state.rememberSingerPrefs == enabled) return Future<void>.value();
    return _persist(state.copyWith(rememberSingerPrefs: enabled));
  }

  Future<void> setKeepScreenAwake(bool enabled) async {
    await _persist(state.copyWith(keepScreenAwake: enabled));
    await applyWakelock(enabled);
  }

  Future<void> applyWakelock(bool enabled) async {
    try {
      if (enabled) {
        await WakelockPlus.enable();
      } else {
        await WakelockPlus.disable();
      }
    } catch (e) {
      debugPrint('Wakelock toggle skipped: $e');
    }
  }

  // ---- Phone Remote ----

  Future<void> setRemoteServerEnabled(bool enabled) async {
    await _persist(state.copyWith(remoteServerEnabled: enabled));
    final LocalRemoteServer server = ref.read(localRemoteServerProvider);
    if (enabled) {
      await server.start(port: state.remoteServerPort);
    } else {
      await server.stop();
    }
  }

  Future<void> setRemoteServerPort(int port) async {
    final AppSettings next = state.copyWith(remoteServerPort: port);
    if (next.remoteServerPort == state.remoteServerPort) return;
    await _persist(next);
    final LocalRemoteServer server = ref.read(localRemoteServerProvider);
    if (state.remoteServerEnabled && server.currentInfo.isRunning) {
      await server.start(port: next.remoteServerPort);
    }
  }

  Future<void> stepRemoteServerPort(int deltaIndex) {
    final int idx = kRemoteServerPortOptions.indexOf(state.remoteServerPort);
    final int baseIdx = idx == -1 ? 0 : idx;
    final int nextIdx =
        (baseIdx + deltaIndex).clamp(0, kRemoteServerPortOptions.length - 1);
    return setRemoteServerPort(kRemoteServerPortOptions[nextIdx]);
  }

  Future<void> setShowCornerQrBadge(
    bool show, {
    bool syncStage = true,
  }) async {
    if (state.showCornerQrBadge != show) {
      await _persist(state.copyWith(showCornerQrBadge: show));
    }
    if (syncStage) {
      ref.read(stageControllerProvider.notifier).setShowQrBadge(show);
    }
  }

  /// Persists Host PIN & lock state emitted by [StageController] without
  /// recursing back into it.
  Future<void> syncHostPinState({
    required String? hostPin,
    required bool hostLocked,
  }) {
    final String? normalized = sanitizeHostPin(hostPin);
    final bool effectiveLocked = normalized != null && hostLocked;
    if (state.hostPin == normalized && state.hostLocked == effectiveLocked) {
      return Future<void>.value();
    }
    return _persist(
      state.copyWith(
        hostPin: normalized,
        clearHostPin: normalized == null,
        hostLocked: effectiveLocked,
      ),
    );
  }

  Future<void> setAllowGuestPlaybackControls(bool allowed) {
    if (state.allowGuestPlaybackControls == allowed) {
      return Future<void>.value();
    }
    return _persist(state.copyWith(allowGuestPlaybackControls: allowed));
  }

  Future<void> setAllowGuestQueueReorder(bool allowed) {
    if (state.allowGuestQueueReorder == allowed) {
      return Future<void>.value();
    }
    return _persist(state.copyWith(allowGuestQueueReorder: allowed));
  }

  Future<void> setAllowGuestSfx(bool allowed) {
    if (state.allowGuestSfx == allowed) {
      return Future<void>.value();
    }
    return _persist(state.copyWith(allowGuestSfx: allowed));
  }

  Future<void> setMaxGuestQueueLength(int maxLen) {
    final AppSettings next = state.copyWith(maxGuestQueueLength: maxLen);
    if (next.maxGuestQueueLength == state.maxGuestQueueLength) {
      return Future<void>.value();
    }
    return _persist(next);
  }

  Future<void> stepMaxGuestQueueLength(int deltaIndex) {
    final int idx =
        kMaxGuestQueueLengthOptions.indexOf(state.maxGuestQueueLength);
    final int baseIdx = idx == -1 ? 0 : idx;
    final int nextIdx =
        (baseIdx + deltaIndex).clamp(0, kMaxGuestQueueLengthOptions.length - 1);
    return setMaxGuestQueueLength(kMaxGuestQueueLengthOptions[nextIdx]);
  }

  // ---- Data & Maintenance ----

  void clearCaches() {
    final LyricsRepository lyrics = ref.read(lyricsRepositoryProvider);
    if (lyrics is LrcLibClient) {
      lyrics.clearCache();
    }
    _clearCaptionCache();
    try {
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    } catch (e) {
      debugPrint('Image cache clear skipped: $e');
    }
  }

  Future<void> resetToDefaults() async {
    const AppSettings defaults = AppSettings.defaults;
    final bool wasServerEnabled = state.remoteServerEnabled;
    final int prevPort = state.remoteServerPort;
    await _persist(defaults);

    unawaited(applyWakelock(defaults.keepScreenAwake));
    final StageController stage = ref.read(stageControllerProvider.notifier);
    stage.setShowQrBadge(defaults.showCornerQrBadge);
    stage.invalidatePreloadedStream();
    stage.clearHostLockFromReset();
    await Future.wait<void>(<Future<void>>[
      stage.setAvSyncOffset(
        defaults.defaultAvSyncOffsetMs,
        persistSetting: false,
      ),
      stage.setVocalBandGamma(
        defaults.vocalBandGamma,
        persistSetting: false,
      ),
      stage.setVocalBassKeepHz(defaults.vocalBassKeepHz),
      stage.setSoundboardVolume(defaults.soundboardVolume),
      stage.setVideoResizeMode(defaults.videoResizeMode),
      stage.setSilenceMonitorConfig(defaults.outroSilenceSensitivity),
    ]);
    ref
        .read(searchControllerProvider.notifier)
        .setKaraokeOnly(defaults.defaultKaraokeSearch);

    final LocalRemoteServer server = ref.read(localRemoteServerProvider);
    if (!wasServerEnabled ||
        !server.currentInfo.isRunning ||
        prevPort != kRemoteServerPort) {
      await server.start(port: defaults.remoteServerPort);
    }
  }
}
