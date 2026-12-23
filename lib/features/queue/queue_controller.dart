import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants.dart';
import '../../data/db/app_database.dart';
import '../../data/lyrics/lrclib_client.dart';
import '../../data/lyrics/youtube_captions.dart';
import '../../data/youtube/stream_extractor.dart';
import '../../player/karaoke_player_controller.dart';
import '../search/search_controller.dart';
import '../settings/app_settings.dart';
import '../settings/settings_controller.dart';
import 'queue_models.dart';

export 'queue_models.dart';

final streamExtractorProvider = Provider<StreamExtractorRepository>(
  (Ref ref) => RetryingStreamExtractor(
    NewPipeStreamExtractor(
      readMaxVideoHeight: () => ref.read(appSettingsProvider).maxVideoHeight,
    ),
  ),
);

final karaokePlayerControllerProvider = Provider<KaraokePlayerController>(
  (Ref ref) {
    final KaraokePlayerController controller = KaraokePlayerController();
    unawaited(controller.initialize());
    ref.onDispose(controller.dispose);
    return controller;
  },
);

final stageControllerProvider =
    NotifierProvider<StageController, StageState>(StageController.new);

/// Orchestrates queue management, Drift SQLite persistence & singer recall,
/// LRCLIB synced lyrics, native stream extraction, and Media3 playback/DSP.
class StageController extends Notifier<StageState> {
  static const Uuid _uuid = Uuid();
  static final RegExp _fourDigitPinPattern = RegExp(r'^\d{4}$');

  late KaraokePlayerController _player;
  StreamSubscription<SilenceDetectedEvent>? _silenceSubscription;
  Timer? _outroTimer;

  String? _preloadedVideoId;
  ResolvedStream? _preloadedStream;
  String? _preloadInFlightVideoId;
  Future<ResolvedStream>? _preloadInFlight;
  int? _preloadFailedGeneration;
  String? _preloadFailedVideoId;

  int _cdnRetryCount = 0;
  int _lastKnownPositionMs = 0;
  int _loadGeneration = 0;
  int? _handledEndedGeneration;
  bool _disposed = false;

  @override
  StageState build() {
    _disposed = false;
    _player = ref.read(karaokePlayerControllerProvider);
    _player.addListener(_onPlayerStateChanged);
    _silenceSubscription = _player.onSilenceDetected.listen(_onSilenceDetected);
    ref.onDispose(() {
      _disposed = true;
      _outroTimer?.cancel();
      _outroTimer = null;
      unawaited(_silenceSubscription?.cancel());
      _silenceSubscription = null;
      _player.removeListener(_onPlayerStateChanged);
    });
    return StageState(playback: _player.value);
  }

  /// Restores persisted `queue_items` and recent favorites from Drift SQLite
  /// on app cold start.
  Future<void> hydrateFromDatabase() async {
    try {
      final AppDatabase db = ref.read(appDatabaseProvider);
      final List<QueueItem> saved = await db.loadQueueItems();
      final List<RecentFavorite> favorites = await db.getRecentFavorites();
      if (_disposed) return;
      state = state.copyWith(
        queue: (saved.isNotEmpty &&
                state.queue.isEmpty &&
                state.currentTrack == null)
            ? List<QueueItem>.unmodifiable(saved)
            : state.queue,
        recentFavorites: favorites,
      );
    } catch (e, st) {
      debugPrint('Failed to hydrate queue from database: $e\n$st');
    }
  }

  /// Applies persisted [AppSettings] values onto stage, player, and search state.
  Future<void> applySavedSettings(AppSettings settings) async {
    if (_disposed) return;
    final String? savedPin = sanitizeHostPin(settings.hostPin);
    state = state.copyWith(
      showQrBadge: settings.showCornerQrBadge,
      hostPin: savedPin,
      clearHostPin: savedPin == null,
      hostLocked: savedPin != null && settings.hostLocked,
    );
    ref
        .read(searchControllerProvider.notifier)
        .setKaraokeOnly(settings.defaultKaraokeSearch);
    if (settings.defaultAvSyncOffsetMs != 0) {
      try {
        await _player.setAvSyncOffset(settings.defaultAvSyncOffsetMs);
      } on MissingPluginException {
        // Ignored in headless test environments.
      } catch (e, st) {
        debugPrint('Failed to apply saved A/V sync offset: $e\n$st');
      }
    }
    if ((settings.vocalBandGamma - kDefaultVocalBandGamma).abs() > 0.001) {
      try {
        await _player.setVocalBandGamma(settings.vocalBandGamma);
      } on MissingPluginException {
        // Ignored in headless test environments.
      } catch (e, st) {
        debugPrint('Failed to apply saved vocal band selectivity: $e\n$st');
      }
    }
    if (settings.vocalBassKeepHz != kDefaultVocalBassKeepHz) {
      await setVocalBassKeepHz(settings.vocalBassKeepHz);
    }
    if ((settings.soundboardVolume - 1.0).abs() > 0.001) {
      await setSoundboardVolume(settings.soundboardVolume);
    }
    if (settings.videoResizeMode != VideoResizeMode.fit) {
      await setVideoResizeMode(settings.videoResizeMode);
    }
    if (settings.outroSilenceSensitivity != OutroSilenceSensitivity.balanced) {
      await setSilenceMonitorConfig(settings.outroSilenceSensitivity);
    }
  }

  void _onPlayerStateChanged() {
    final KaraokePlaybackState nextPlayback = _player.value;
    if (nextPlayback.status != KaraokePlaybackStatus.error &&
        nextPlayback.positionMs > 0) {
      _lastKnownPositionMs = nextPlayback.positionMs;
    }

    bool shouldClearRecovery = false;
    if (nextPlayback.status == KaraokePlaybackStatus.playing) {
      _cdnRetryCount = 0;
      if (state.isRecoveringStream) {
        shouldClearRecovery = true;
      }
    }

    final bool structuralChange =
        shouldClearRecovery || !state.playback.sameExceptPosition(nextPlayback);
    if (structuralChange) {
      state = state.copyWith(
        playback: nextPlayback,
        isRecoveringStream: shouldClearRecovery ? false : state.isRecoveringStream,
      );
    }

    // Cancel outro countdown if playback paused, queue emptied, or user sought < 80%.
    if (state.outroTransition != null) {
      final bool belowOutro = nextPlayback.durationMs > 0 &&
          nextPlayback.positionMs <
              (nextPlayback.durationMs * kOutroTriggerProgress).round();
      if (!nextPlayback.isPlaying || state.queue.isEmpty || belowOutro) {
        _cancelOutroCountdown();
      }
    }

    // Preload queue[0] stream URL when current track reaches >= 80%.
    if (state.currentTrack != null &&
        !state.isResolvingStream &&
        state.queue.isNotEmpty &&
        ref.read(appSettingsProvider).preloadNextTrackEnabled &&
        nextPlayback.durationMs > 0 &&
        nextPlayback.positionMs >=
            (nextPlayback.durationMs * kPreloadTriggerProgress).round()) {
      _maybePreloadNextTrack(state.queue.first.videoId, _loadGeneration);
    }

    // Auto-retry recoverable CDN expiry errors by re-extracting and resuming.
    if (nextPlayback.status == KaraokePlaybackStatus.error &&
        nextPlayback.isRecoverableError &&
        state.currentTrack != null &&
        !state.isResolvingStream &&
        !state.isRecoveringStream &&
        _cdnRetryCount < kMaxCdnPlaybackRetries) {
      _cdnRetryCount++;
      _cancelOutroCountdown();
      final QueueItem failedTrack = state.currentTrack!;
      final int resumePositionMs = _lastKnownPositionMs;
      final int expectedGeneration = _loadGeneration;
      state = state.copyWith(
        isRecoveringStream: true,
        clearExtractionError: true,
      );
      Future<void>.microtask(
        () => _recoverCurrentTrackFromCdnError(
          failedTrack,
          resumePositionMs,
          expectedGeneration,
        ),
      );
      return;
    }

    if (nextPlayback.status == KaraokePlaybackStatus.ended &&
        state.currentTrack != null &&
        !state.isResolvingStream &&
        _handledEndedGeneration != _loadGeneration) {
      _cancelOutroCountdown();
      _handledEndedGeneration = _loadGeneration;
      Future<void>.microtask(_advanceAfterTrackEnded);
    }
  }

  void _onSilenceDetected(SilenceDetectedEvent event) {
    if (_disposed ||
        !ref.read(appSettingsProvider).smartOutroSkipEnabled ||
        state.currentTrack == null ||
        state.isResolvingStream ||
        state.isRecoveringStream ||
        state.outroTransition != null ||
        state.queue.isEmpty ||
        !state.playback.isPlaying) {
      return;
    }

    final int durationMs = event.durationMs > 0
        ? event.durationMs
        : _player.value.durationMs;
    final int positionMs = event.positionMs > 0
        ? event.positionMs
        : _player.value.positionMs;
    if (durationMs <= 0 ||
        positionMs < (durationMs * kOutroTriggerProgress).round()) {
      return;
    }

    _startOutroCountdown(state.queue.first);
  }

  void _startOutroCountdown(QueueItem nextTrack) {
    _outroTimer?.cancel();
    final int countdownSeconds =
        ref.read(appSettingsProvider).outroCountdownSeconds;
    state = state.copyWith(
      outroTransition: OutroTransition(
        nextTrack: nextTrack,
        remainingSeconds: countdownSeconds,
      ),
    );
    _outroTimer = Timer.periodic(const Duration(seconds: 1), (Timer timer) {
      if (_disposed ||
          state.currentTrack == null ||
          state.queue.isEmpty ||
          !state.playback.isPlaying) {
        _cancelOutroCountdown();
        return;
      }
      final OutroTransition? transition = state.outroTransition;
      if (transition == null) {
        timer.cancel();
        _outroTimer = null;
        return;
      }
      final int nextRemaining = transition.remainingSeconds - 1;
      if (nextRemaining <= 0) {
        _cancelOutroCountdown();
        unawaited(skipToNext());
      } else {
        state = state.copyWith(
          outroTransition: transition.copyWith(
            nextTrack: state.queue.first,
            remainingSeconds: nextRemaining,
          ),
        );
      }
    });
  }

  void _cancelOutroCountdown() {
    _outroTimer?.cancel();
    _outroTimer = null;
    if (!_disposed && state.outroTransition != null) {
      state = state.copyWith(clearOutroTransition: true);
    }
  }

  void _syncOutroWithQueue() {
    final OutroTransition? transition = state.outroTransition;
    if (transition == null) return;
    if (state.queue.isEmpty) {
      _cancelOutroCountdown();
    } else if (transition.nextTrack.id != state.queue.first.id ||
        transition.nextTrack.semitoneOffset != state.queue.first.semitoneOffset) {
      state = state.copyWith(
        outroTransition: transition.copyWith(nextTrack: state.queue.first),
      );
    }
  }

  void _maybePreloadNextTrack(String videoId, int generation) {
    final ResolvedStream? cached = _preloadedStream;
    if (_preloadedVideoId == videoId &&
        cached != null &&
        DateTime.now().difference(cached.extractedAt) <
            kPreloadedStreamMaxAge) {
      return;
    }
    if (_preloadInFlightVideoId == videoId && _preloadInFlight != null) {
      return;
    }
    if (_preloadFailedGeneration == generation &&
        _preloadFailedVideoId == videoId) {
      return;
    }

    final StreamExtractorRepository extractor =
        ref.read(streamExtractorProvider);
    final Future<ResolvedStream> future = extractor.resolveStreams(videoId);
    _preloadInFlightVideoId = videoId;
    _preloadInFlight = future;

    unawaited(
      future.then(
        (ResolvedStream resolved) {
          if (_preloadInFlight == future) {
            _preloadInFlight = null;
            _preloadInFlightVideoId = null;
          }
          if (_disposed ||
              state.queue.isEmpty ||
              state.queue.first.videoId != videoId) {
            return;
          }
          _preloadedVideoId = videoId;
          _preloadedStream = resolved;
          _preloadFailedGeneration = null;
          _preloadFailedVideoId = null;
          state = state.copyWith(isNextTrackPreloaded: true);
        },
        onError: (Object error, StackTrace st) {
          if (_preloadInFlight == future) {
            _preloadInFlight = null;
            _preloadInFlightVideoId = null;
          }
          _preloadFailedGeneration = generation;
          _preloadFailedVideoId = videoId;
          debugPrint('Next-track preload skipped for "$videoId": $error');
        },
      ),
    );
  }

  void _syncPreloadCacheWithQueue() {
    final String? headVideoId =
        state.queue.isEmpty ? null : state.queue.first.videoId;
    if (headVideoId == null || headVideoId != _preloadedVideoId) {
      _preloadedVideoId = null;
      _preloadedStream = null;
      if (state.isNextTrackPreloaded) {
        state = state.copyWith(isNextTrackPreloaded: false);
      }
    }
  }

  void _clearPreloadCache() {
    _preloadedVideoId = null;
    _preloadedStream = null;
    _preloadInFlightVideoId = null;
    _preloadInFlight = null;
    _preloadFailedGeneration = null;
    _preloadFailedVideoId = null;
    if (!_disposed && state.isNextTrackPreloaded) {
      state = state.copyWith(isNextTrackPreloaded: false);
    }
  }

  Future<void> _recoverCurrentTrackFromCdnError(
    QueueItem track,
    int resumePositionMs,
    int expectedGeneration,
  ) async {
    if (_disposed ||
        expectedGeneration != _loadGeneration ||
        state.currentTrack?.id != track.id) {
      return;
    }
    await _startTrack(
      track,
      bypassPreload: true,
      startPositionMs: resumePositionMs,
      isRecovery: true,
    );
  }

  Future<void> _advanceAfterTrackEnded() async {
    if (state.currentTrack == null || state.isResolvingStream) return;
    await skipToNext();
  }

  Future<void> playNow(
    YoutubeTrack track, {
    String singerName = 'Host',
    bool defaultLyricsEnabled = false,
  }) async {
    final QueueItem item = await _buildQueueItemWithRecall(
      track,
      singerName: singerName,
      defaultLyricsEnabled: defaultLyricsEnabled,
    );
    await _startTrack(item);
  }

  Future<void> enqueue(
    YoutubeTrack track, {
    String singerName = 'Host',
    bool playIfIdle = true,
    bool defaultLyricsEnabled = false,
  }) async {
    final QueueItem item = await _buildQueueItemWithRecall(
      track,
      singerName: singerName,
      defaultLyricsEnabled: defaultLyricsEnabled,
    );
    if (state.currentTrack == null && playIfIdle) {
      await _startTrack(item);
      return;
    }
    state = state.copyWith(
      queue: List<QueueItem>.unmodifiable(<QueueItem>[...state.queue, item]),
    );
    _syncPreloadCacheWithQueue();
    _syncOutroWithQueue();
    unawaited(_persistQueue());
  }

  Future<void> playNext(
    YoutubeTrack track, {
    String singerName = 'Host',
    bool playIfIdle = true,
    bool defaultLyricsEnabled = false,
  }) async {
    final QueueItem item = await _buildQueueItemWithRecall(
      track,
      singerName: singerName,
      defaultLyricsEnabled: defaultLyricsEnabled,
    );
    if (state.currentTrack == null && playIfIdle) {
      await _startTrack(item);
      return;
    }
    state = state.copyWith(
      queue: List<QueueItem>.unmodifiable(<QueueItem>[item, ...state.queue]),
    );
    _syncPreloadCacheWithQueue();
    _syncOutroWithQueue();
    unawaited(_persistQueue());
  }

  void removeFromQueue(String itemId) {
    final List<QueueItem> updated = state.queue
        .where((QueueItem item) => item.id != itemId)
        .toList(growable: false);
    state = state.copyWith(queue: List<QueueItem>.unmodifiable(updated));
    _syncPreloadCacheWithQueue();
    _syncOutroWithQueue();
    unawaited(_persistQueue());
  }

  void moveQueueItem(int fromIndex, int toIndex) {
    final List<QueueItem> current = state.queue;
    if (fromIndex < 0 ||
        fromIndex >= current.length ||
        toIndex < 0 ||
        toIndex >= current.length ||
        fromIndex == toIndex) {
      return;
    }
    final List<QueueItem> mutable = List<QueueItem>.from(current);
    final QueueItem moved = mutable.removeAt(fromIndex);
    mutable.insert(toIndex, moved);
    state = state.copyWith(queue: List<QueueItem>.unmodifiable(mutable));
    _syncPreloadCacheWithQueue();
    _syncOutroWithQueue();
    unawaited(_persistQueue());
  }

  Future<void> playQueueItemNow(String itemId) async {
    final int index =
        state.queue.indexWhere((QueueItem item) => item.id == itemId);
    if (index == -1) return;
    final QueueItem target = state.queue[index];
    final List<QueueItem> remaining = List<QueueItem>.from(state.queue)
      ..removeAt(index);
    state = state.copyWith(queue: List<QueueItem>.unmodifiable(remaining));
    _syncPreloadCacheWithQueue();
    _cancelOutroCountdown();
    unawaited(_persistQueue());
    await _startTrack(target);
  }

  void clearQueue() {
    if (state.queue.isEmpty) return;
    state = state.copyWith(queue: const <QueueItem>[]);
    _syncPreloadCacheWithQueue();
    _cancelOutroCountdown();
    unawaited(_persistQueue());
  }

  Future<void> skipToNext() async {
    _cancelOutroCountdown();
    if (state.queue.isEmpty) {
      await stopAndReturnIdle();
      return;
    }
    final QueueItem next = state.queue.first;
    final List<QueueItem> remaining =
        List<QueueItem>.unmodifiable(state.queue.skip(1));
    state = state.copyWith(queue: remaining);
    unawaited(_persistQueue());
    await _startTrack(next);
  }

  Future<void> retryCurrentTrack() async {
    final QueueItem? current = state.currentTrack;
    if (current == null) return;
    _cdnRetryCount = 0;
    await _startTrack(current, bypassPreload: true);
  }

  Future<void> restartCurrent() async {
    _cancelOutroCountdown();
    _lastKnownPositionMs = 0;
    await _player.seekTo(0);
    await _player.play();
  }

  Future<void> stopAndReturnIdle() async {
    _cancelOutroCountdown();
    _clearPreloadCache();
    _cdnRetryCount = 0;
    _lastKnownPositionMs = 0;
    _loadGeneration++;
    _handledEndedGeneration = null;
    final bool wasVocalCut =
        (state.currentTrack?.vocalCut ?? false) || state.playback.vocalCutEnabled;
    final bool wasLyricsActive =
        (state.currentTrack?.lyricsEnabled ?? false) || state.playback.lyricsActive;
    state = state.copyWith(
      clearCurrentTrack: true,
      clearResolvedStream: true,
      clearExtractionError: true,
      clearActiveLyrics: true,
      clearOutroTransition: true,
      isLoadingLyrics: false,
      isResolvingStream: false,
      isRecoveringStream: false,
    );
    if (wasVocalCut) {
      try {
        await _player.setVocalCut(false);
      } catch (e, st) {
        debugPrint('Failed to reset vocal cut on idle: $e\n$st');
      }
    }
    if (wasLyricsActive) {
      try {
        await _player.setLyricsActive(false);
      } catch (e, st) {
        debugPrint('Failed to reset lyrics active on idle: $e\n$st');
      }
    }
    await _player.stop();
  }

  Future<void> togglePlayPause() => _player.togglePlayPause();

  Future<void> play() => _player.play();

  Future<void> pause() => _player.pause();

  Future<void> seekRelative(int deltaMs) => _player.seekRelative(deltaMs);

  Future<void> setPitch(int semitones) async {
    final int clamped = semitones.clamp(kMinSemitones, kMaxSemitones);
    await _player.setPitch(clamped);
    final QueueItem? current = state.currentTrack;
    if (current != null) {
      final QueueItem updated = current.copyWith(semitoneOffset: clamped);
      state = state.copyWith(currentTrack: updated);
      unawaited(_persistTrackPrefs(updated));
    }
  }

  Future<void> stepPitch(int delta) {
    return setPitch(state.playback.semitones + delta);
  }

  Future<void> setTempo(double tempo) async {
    final double clamped =
        ((tempo.clamp(kMinTempo, kMaxTempo)) * 100).round() / 100.0;
    await _player.setTempo(clamped);
    final QueueItem? current = state.currentTrack;
    if (current != null) {
      final QueueItem updated = current.copyWith(tempoMultiplier: clamped);
      state = state.copyWith(currentTrack: updated);
      unawaited(_persistTrackPrefs(updated));
    }
  }

  Future<void> stepTempo(double delta) {
    return setTempo(state.playback.tempo + delta);
  }

  Future<void> resetKeyAndTempo() async {
    await setPitch(0);
    await setTempo(1.0);
  }

  /// Cancels any active smart outro countdown when the setting is turned off.
  void cancelOutroIfDisabled() {
    _cancelOutroCountdown();
  }

  /// Drops cached next-track preloaded stream (e.g., when video quality cap changes).
  void invalidatePreloadedStream() {
    _clearPreloadCache();
  }

  /// Clears saved singers and key/tempo memory from SQLite and stage state.
  Future<void> clearSingerHistory() async {
    await ref.read(appDatabaseProvider).clearSingerHistory();
    if (!_disposed) {
      state = state.copyWith(recentFavorites: const <RecentFavorite>[]);
    }
  }

  void setShowQrBadge(bool show) {
    if (state.showQrBadge == show) return;
    state = state.copyWith(showQrBadge: show);
  }

  void toggleQrBadge() {
    final bool next = !state.showQrBadge;
    state = state.copyWith(showQrBadge: next);
    unawaited(
      ref
          .read(appSettingsProvider.notifier)
          .setShowCornerQrBadge(next, syncStage: false),
    );
  }

  Future<void> setVocalCut(bool enabled) async {
    final QueueItem? current = state.currentTrack;
    double targetVolume =
        (current?.vocalVolume ?? state.playback.vocalVolume)
            .clamp(kMinVocalVolume, kMaxVocalVolume);
    if (enabled && targetVolume >= 0.995) {
      targetVolume = ref.read(appSettingsProvider).defaultVocalCutVolume;
    }

    if (enabled) {
      await _player.setVocalVolume(targetVolume);
      await _player.setVocalCut(true);
    } else {
      await _player.setVocalCut(false);
    }

    if (current != null) {
      final QueueItem updated = current.copyWith(
        vocalCut: enabled,
        vocalVolume: targetVolume,
      );
      state = state.copyWith(currentTrack: updated);
      unawaited(_persistTrackPrefs(updated));
    }
  }

  Future<void> setVocalVolume(double volume) async {
    final double clamped =
        ((volume.clamp(kMinVocalVolume, kMaxVocalVolume)) * 100).round() /
            100.0;
    final QueueItem? current = state.currentTrack;

    if (clamped >= 0.995) {
      await _player.setVocalCut(false);
      if (current != null) {
        final double preservedVolume =
            current.vocalVolume >= 0.995 ? kDefaultVocalCutVolume : current.vocalVolume;
        final QueueItem updated = current.copyWith(
          vocalCut: false,
          vocalVolume: preservedVolume,
        );
        state = state.copyWith(currentTrack: updated);
        unawaited(_persistTrackPrefs(updated));
      }
      return;
    }

    await _player.setVocalVolume(clamped);
    await _player.setVocalCut(true);
    if (current != null) {
      final QueueItem updated = current.copyWith(
        vocalCut: true,
        vocalVolume: clamped,
      );
      state = state.copyWith(currentTrack: updated);
      unawaited(_persistTrackPrefs(updated));
    }
  }

  Future<void> stepVocalVolume(double delta) {
    final bool vocalCutOn =
        state.currentTrack?.vocalCut ?? state.playback.vocalCutEnabled;
    final double currentEffective = vocalCutOn
        ? (state.currentTrack?.vocalVolume ?? state.playback.vocalVolume)
        : kMaxVocalVolume;
    return setVocalVolume(currentEffective + delta);
  }

  Future<void> setLyricsEnabled(
    bool enabled, {
    bool persistPref = true,
  }) async {
    await _player.setLyricsActive(enabled);
    final QueueItem? current = state.currentTrack;
    if (current != null) {
      final QueueItem updated = current.copyWith(lyricsEnabled: enabled);
      state = state.copyWith(currentTrack: updated);
      if (persistPref) {
        unawaited(_persistTrackPrefs(updated));
      }

      if (enabled && state.activeLyrics == null && !state.isLoadingLyrics) {
        unawaited(_fetchLyricsForTrack(updated, _loadGeneration));
      }
    }
  }

  Future<void> setAvSyncOffset(
    int offsetMs, {
    bool persistSetting = true,
  }) async {
    final int clamped = clampAndRoundAvSync(offsetMs);
    await _player.setAvSyncOffset(clamped);
    if (persistSetting) {
      unawaited(
        ref
            .read(appSettingsProvider.notifier)
            .setDefaultAvSyncOffsetMs(clamped, syncPlayer: false),
      );
    }
  }

  Future<void> stepAvSyncOffset(int deltaMs) {
    return setAvSyncOffset(state.playback.avSyncOffsetMs + deltaMs);
  }

  Future<void> setVocalBandGamma(
    double gamma, {
    bool persistSetting = true,
  }) async {
    final double clamped = clampAndRoundVocalBandGamma(gamma);
    try {
      await _player.setVocalBandGamma(clamped);
    } on MissingPluginException {
      // Ignored in headless test environments.
    }
    if (persistSetting) {
      unawaited(
        ref
            .read(appSettingsProvider.notifier)
            .setVocalBandGamma(clamped, syncPlayer: false),
      );
    }
  }

  Future<void> setVocalBassKeepHz(int hz) async {
    try {
      await _player.setVocalBassKeepHz(hz);
    } on MissingPluginException {
      // Ignored in headless test environments.
    } catch (e, st) {
      debugPrint('Failed to apply vocal bass keep Hz: $e\n$st');
    }
  }

  Future<void> setSoundboardVolume(double volume) async {
    try {
      await _player.setSoundboardVolume(volume);
    } on MissingPluginException {
      // Ignored in headless test environments.
    } catch (e, st) {
      debugPrint('Failed to apply soundboard volume: $e\n$st');
    }
  }

  Future<void> setVideoResizeMode(VideoResizeMode mode) async {
    try {
      await _player.setVideoResizeMode(mode.key);
    } on MissingPluginException {
      // Ignored in headless test environments.
    } catch (e, st) {
      debugPrint('Failed to apply video resize mode: $e\n$st');
    }
  }

  Future<void> setSilenceMonitorConfig(
    OutroSilenceSensitivity sensitivity,
  ) async {
    try {
      await _player.setSilenceMonitorConfig(
        thresholdDbfs: sensitivity.thresholdDbfs,
        requiredWindows: sensitivity.requiredWindows,
      );
    } on MissingPluginException {
      // Ignored in headless test environments.
    } catch (e, st) {
      debugPrint('Failed to apply silence monitor config: $e\n$st');
    }
  }

  /// Sets a 4-digit Host PIN and locks queue deletion & skip from phone remotes.
  bool enableHostLockWithPin(String pin) {
    final String normalized = pin.trim();
    if (!_fourDigitPinPattern.hasMatch(normalized)) return false;
    state = state.copyWith(hostPin: normalized, hostLocked: true);
    unawaited(
      ref
          .read(appSettingsProvider.notifier)
          .syncHostPinState(hostPin: normalized, hostLocked: true),
    );
    return true;
  }

  /// Re-locks the stage using the previously configured 4-digit Host PIN.
  bool lockHost() {
    if (!state.hasHostPin) return false;
    state = state.copyWith(hostLocked: true);
    unawaited(
      ref
          .read(appSettingsProvider.notifier)
          .syncHostPinState(hostPin: state.hostPin, hostLocked: true),
    );
    return true;
  }

  /// Unlocks the stage when [pin] matches the configured Host PIN.
  bool unlockHostWithPin(String pin) {
    if (!state.hostLocked) return true;
    if (pin.trim() == state.hostPin) {
      state = state.copyWith(hostLocked: false);
      unawaited(
        ref
            .read(appSettingsProvider.notifier)
            .syncHostPinState(hostPin: state.hostPin, hostLocked: false),
      );
      return true;
    }
    return false;
  }

  /// Clears the Host PIN (requires matching [pin] when currently locked).
  bool clearHostPin({String? pin}) {
    if (state.hostLocked && pin?.trim() != state.hostPin) return false;
    state = state.copyWith(hostLocked: false, clearHostPin: true);
    unawaited(
      ref
          .read(appSettingsProvider.notifier)
          .syncHostPinState(hostPin: null, hostLocked: false),
    );
    return true;
  }

  /// Force-clears Host PIN lock during factory settings reset.
  void clearHostLockFromReset() {
    if (state.hostLocked || state.hostPin != null) {
      state = state.copyWith(hostLocked: false, clearHostPin: true);
    }
  }

  String? triggerSfx(String sfxId) {
    final String normalized = sfxId.trim().toLowerCase();
    if (!kAllowedSfxIds.contains(normalized)) {
      return null;
    }
    unawaited(_player.playSfx(normalized));
    return normalized;
  }

  Future<QueueItem> _buildQueueItemWithRecall(
    YoutubeTrack track, {
    required String singerName,
    bool defaultLyricsEnabled = false,
  }) async {
    final AppSettings settings = ref.read(appSettingsProvider);
    final String normalizedSinger =
        singerName.trim().isEmpty ? 'Host' : singerName.trim();
    int semitoneOffset = 0;
    double tempoMultiplier = 1.0;
    bool vocalCut = false;
    double vocalVolume = settings.defaultVocalCutVolume;
    bool lyricsEnabled = switch (settings.defaultLyricsBehavior) {
      DefaultLyricsBehavior.alwaysOn => true,
      DefaultLyricsBehavior.alwaysOff => false,
      DefaultLyricsBehavior.autoSongsOnly => defaultLyricsEnabled,
    };

    try {
      final AppDatabase db = ref.read(appDatabaseProvider);
      await db.upsertSinger(normalizedSinger);
      if (settings.rememberSingerPrefs) {
        final SingerSongPref? pref =
            await db.getSingerSongPref(normalizedSinger, track.videoId);
        if (pref != null) {
          semitoneOffset =
              pref.semitoneOffset.clamp(kMinSemitones, kMaxSemitones);
          tempoMultiplier =
              ((pref.tempoMultiplier.clamp(kMinTempo, kMaxTempo)) * 100)
                      .round() /
                  100.0;
          vocalCut = pref.vocalCutDefault;
          vocalVolume = ((pref.vocalVolumeDefault
                          .clamp(kMinVocalVolume, kMaxVocalVolume)) *
                      100)
                  .round() /
              100.0;
          lyricsEnabled = pref.lyricsDefault;
        }
      }
    } catch (e, st) {
      debugPrint('Singer recall skipped for "$normalizedSinger": $e\n$st');
    }

    return QueueItem.fromTrack(
      track,
      id: _uuid.v4(),
      singerName: normalizedSinger,
      semitoneOffset: semitoneOffset,
      tempoMultiplier: tempoMultiplier,
      vocalCut: vocalCut,
      vocalVolume: vocalVolume,
      lyricsEnabled: lyricsEnabled,
    );
  }

  Future<void> _persistQueue() async {
    if (_disposed) return;
    try {
      final AppDatabase db = ref.read(appDatabaseProvider);
      await db.replaceQueueItems(state.queue);
    } catch (e, st) {
      if (!_disposed) {
        debugPrint('Failed to persist queue: $e\n$st');
      }
    }
  }

  Future<void> _persistTrackPrefs(QueueItem track) async {
    if (_disposed) return;
    try {
      final AppDatabase db = ref.read(appDatabaseProvider);
      await db.saveSingerSongPref(
        singerName: track.singerName,
        videoId: track.videoId,
        title: track.title,
        semitoneOffset: track.semitoneOffset,
        tempoMultiplier: track.tempoMultiplier,
        vocalCutDefault: track.vocalCut,
        vocalVolumeDefault: track.vocalVolume,
        lyricsDefault: track.lyricsEnabled,
        channelName: track.channelName,
        durationSec: track.durationSec,
        thumbnailUrl: track.thumbnailUrl,
      );
      final List<RecentFavorite> favorites = await db.getRecentFavorites();
      if (!_disposed) {
        state = state.copyWith(recentFavorites: favorites);
      }
    } catch (e, st) {
      if (!_disposed) {
        debugPrint('Failed to persist singer preferences: $e\n$st');
      }
    }
  }

  Future<void> _fetchLyricsForTrack(QueueItem track, int generation) async {
    state = state.copyWith(isLoadingLyrics: true);
    SyncedLyrics? lyrics;
    try {
      final LyricsRepository repo = ref.read(lyricsRepositoryProvider);
      lyrics = await repo.fetchSyncedLyrics(
        videoId: track.videoId,
        title: track.title,
        channelName: track.channelName,
        durationSec: track.durationSec,
      );
    } catch (e, st) {
      debugPrint('Failed to fetch lyrics for "${track.videoId}": $e\n$st');
    }

    if (_disposed || generation != _loadGeneration) return;

    if (lyrics != null) {
      state = state.copyWith(
        activeLyrics: lyrics,
        isLoadingLyrics: false,
      );
      return;
    }

    final LyricsFallbackMode fallbackMode =
        ref.read(appSettingsProvider).lyricsFallbackMode;
    final List<SubtitleCandidate> subtitles = _filterSubtitlesForFallbackMode(
      state.resolvedStream?.subtitles ?? const <SubtitleCandidate>[],
      fallbackMode,
    );
    if (subtitles.isNotEmpty) {
      await _fetchYouTubeCaptionsFallback(track, subtitles, generation);
      return;
    }

    state = state.copyWith(
      clearActiveLyrics: true,
      isLoadingLyrics: false,
    );
  }

  List<SubtitleCandidate> _filterSubtitlesForFallbackMode(
    List<SubtitleCandidate> raw,
    LyricsFallbackMode mode,
  ) {
    if (raw.isEmpty) return const <SubtitleCandidate>[];
    return switch (mode) {
      LyricsFallbackMode.lrclibOnly => const <SubtitleCandidate>[],
      LyricsFallbackMode.lrclibAndManualCaptions => raw
          .where((SubtitleCandidate s) => !s.isAutoGenerated)
          .toList(growable: false),
      LyricsFallbackMode.lrclibAndAllCaptions => raw,
    };
  }

  Future<void> _fetchYouTubeCaptionsFallback(
    QueueItem track,
    List<SubtitleCandidate> subtitles,
    int generation,
  ) async {
    if (_disposed || generation != _loadGeneration) return;
    if (subtitles.isEmpty) {
      state = state.copyWith(
        clearActiveLyrics: true,
        isLoadingLyrics: false,
      );
      return;
    }

    state = state.copyWith(isLoadingLyrics: true);
    try {
      final YouTubeCaptionsRepository captionsRepo =
          ref.read(youtubeCaptionsRepositoryProvider);
      final SyncedLyrics? captions = await captionsRepo.fetchCaptions(
        subtitles: subtitles,
        trackName: track.title,
        artistName: track.channelName,
      );
      if (_disposed || generation != _loadGeneration) return;
      final SyncedLyrics? taggedCaptions = captions == null
          ? null
          : (captions.source == LyricsSource.youtubeCaptions
              ? captions
              : captions.copyWith(source: LyricsSource.youtubeCaptions));
      state = state.copyWith(
        activeLyrics: taggedCaptions,
        clearActiveLyrics: taggedCaptions == null,
        isLoadingLyrics: false,
      );
    } catch (e, st) {
      debugPrint(
        'Failed to fetch YouTube captions for "${track.videoId}": $e\n$st',
      );
      if (_disposed || generation != _loadGeneration) return;
      state = state.copyWith(
        clearActiveLyrics: true,
        isLoadingLyrics: false,
      );
    }
  }

  Future<void> _startTrack(
    QueueItem track, {
    bool bypassPreload = false,
    int startPositionMs = 0,
    bool isRecovery = false,
  }) async {
    _cancelOutroCountdown();
    final int generation = ++_loadGeneration;
    _handledEndedGeneration = null;
    if (!isRecovery) {
      _cdnRetryCount = 0;
      _lastKnownPositionMs = 0;
    }

    state = state.copyWith(
      currentTrack: track,
      isResolvingStream: true,
      isRecoveringStream: isRecovery,
      clearResolvedStream: true,
      clearExtractionError: true,
      clearOutroTransition: true,
      clearActiveLyrics: isRecovery ? false : true,
      isLoadingLyrics: false,
    );

    if (!isRecovery) {
      unawaited(_persistTrackPrefs(track));
      if (track.lyricsEnabled) {
        unawaited(_fetchLyricsForTrack(track, generation));
      }
    }

    try {
      ResolvedStream? resolved;
      if (!bypassPreload) {
        final ResolvedStream? cached = _preloadedStream;
        if (_preloadedVideoId == track.videoId &&
            cached != null &&
            DateTime.now().difference(cached.extractedAt) <
                kPreloadedStreamMaxAge) {
          resolved = cached;
          _preloadedVideoId = null;
          _preloadedStream = null;
        } else if (_preloadInFlightVideoId == track.videoId &&
            _preloadInFlight != null) {
          final Future<ResolvedStream> pending = _preloadInFlight!;
          _preloadInFlight = null;
          _preloadInFlightVideoId = null;
          try {
            resolved = await pending;
          } catch (_) {
            // Fall through to a fresh resolve below.
          }
        }
      }

      if (generation != _loadGeneration) return;

      _syncPreloadCacheWithQueue();
      if (resolved == null) {
        final StreamExtractorRepository extractor =
            ref.read(streamExtractorProvider);
        resolved = await extractor.resolveStreams(track.videoId);
      }
      if (generation != _loadGeneration) return;

      await _player.load(
        videoUrl: resolved.videoUrl,
        audioUrl: resolved.audioUrl,
        autoPlay: true,
        semitones: track.semitoneOffset,
        tempo: track.tempoMultiplier,
        vocalCut: track.vocalCut,
        vocalVolume: track.vocalVolume,
        lyricsActive: state.currentTrack?.lyricsEnabled ?? track.lyricsEnabled,
        startPositionMs: startPositionMs,
      );
      if (generation != _loadGeneration) return;

      state = state.copyWith(
        isResolvingStream: false,
        isRecoveringStream: false,
        resolvedStream: resolved,
      );

      // If LRCLIB already missed before stream resolution completed, fall back
      // to YouTube captions now that SubtitleCandidate URLs are available.
      final List<SubtitleCandidate> fallbackSubtitles =
          _filterSubtitlesForFallbackMode(
        resolved.subtitles,
        ref.read(appSettingsProvider).lyricsFallbackMode,
      );
      if ((state.currentTrack?.lyricsEnabled ?? false) &&
          state.activeLyrics == null &&
          !state.isLoadingLyrics &&
          fallbackSubtitles.isNotEmpty) {
        unawaited(
          _fetchYouTubeCaptionsFallback(track, fallbackSubtitles, generation),
        );
      }
    } catch (e, st) {
      if (generation != _loadGeneration) return;
      state = state.copyWith(
        isResolvingStream: false,
        isRecoveringStream: false,
        extractionError: toUserFacingErrorMessage(
          e,
          fallback: 'Could not load this song. Please try again.',
          stackTrace: st,
        ),
      );
    }
  }
}
