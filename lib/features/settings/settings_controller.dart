import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/constants.dart';
import '../../core/stage_theme.dart';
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

  Future<void> setPreloadNextTrackEnabled(bool enabled) {
    return _persist(state.copyWith(preloadNextTrackEnabled: enabled));
  }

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

  Future<void> resetToDefaults() async {
    const AppSettings defaults = AppSettings.defaults;
    final bool wasServerEnabled = state.remoteServerEnabled;
    final int prevPort = state.remoteServerPort;
    await _persist(defaults);

    await applyWakelock(defaults.keepScreenAwake);
    ref
        .read(stageControllerProvider.notifier)
        .setShowQrBadge(defaults.showCornerQrBadge);
    await ref
        .read(stageControllerProvider.notifier)
        .setAvSyncOffset(defaults.defaultAvSyncOffsetMs, persistSetting: false);
    await ref
        .read(stageControllerProvider.notifier)
        .setVocalBandGamma(defaults.vocalBandGamma, persistSetting: false);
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
