import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants.dart';
import '../../data/youtube/stream_extractor.dart';
import '../../player/karaoke_player_controller.dart';
import 'queue_models.dart';

export 'queue_models.dart';

final streamExtractorProvider = Provider<StreamExtractorRepository>(
  (Ref ref) => const NewPipeStreamExtractor(),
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

/// Orchestrates queue management, background Isolate stream extraction, and
/// native Media3 playback/DSP controls for the 10-foot StageScreen.
class StageController extends Notifier<StageState> {
  static const Uuid _uuid = Uuid();

  late KaraokePlayerController _player;
  int _loadGeneration = 0;
  int? _handledEndedGeneration;

  @override
  StageState build() {
    _player = ref.read(karaokePlayerControllerProvider);
    _player.addListener(_onPlayerStateChanged);
    ref.onDispose(() {
      _player.removeListener(_onPlayerStateChanged);
    });
    return StageState(playback: _player.value);
  }

  void _onPlayerStateChanged() {
    final KaraokePlaybackState nextPlayback = _player.value;
    state = state.copyWith(playback: nextPlayback);

    if (nextPlayback.status == KaraokePlaybackStatus.ended &&
        state.currentTrack != null &&
        !state.isResolvingStream &&
        _handledEndedGeneration != _loadGeneration) {
      _handledEndedGeneration = _loadGeneration;
      Future<void>.microtask(_advanceAfterTrackEnded);
    }
  }

  Future<void> _advanceAfterTrackEnded() async {
    if (state.currentTrack == null || state.isResolvingStream) return;
    await skipToNext();
  }

  Future<void> playNow(
    YoutubeTrack track, {
    String singerName = 'Host',
  }) async {
    final QueueItem item = QueueItem.fromTrack(
      track,
      id: _uuid.v4(),
      singerName: singerName,
    );
    await _startTrack(item);
  }

  Future<void> enqueue(
    YoutubeTrack track, {
    String singerName = 'Host',
    bool playIfIdle = true,
  }) async {
    final QueueItem item = QueueItem.fromTrack(
      track,
      id: _uuid.v4(),
      singerName: singerName,
    );
    if (state.currentTrack == null && playIfIdle) {
      await _startTrack(item);
      return;
    }
    state = state.copyWith(
      queue: List<QueueItem>.unmodifiable(<QueueItem>[...state.queue, item]),
    );
  }

  Future<void> playNext(
    YoutubeTrack track, {
    String singerName = 'Host',
  }) async {
    final QueueItem item = QueueItem.fromTrack(
      track,
      id: _uuid.v4(),
      singerName: singerName,
    );
    if (state.currentTrack == null) {
      await _startTrack(item);
      return;
    }
    state = state.copyWith(
      queue: List<QueueItem>.unmodifiable(<QueueItem>[item, ...state.queue]),
    );
  }

  void removeFromQueue(String itemId) {
    final List<QueueItem> updated = state.queue
        .where((QueueItem item) => item.id != itemId)
        .toList(growable: false);
    state = state.copyWith(queue: List<QueueItem>.unmodifiable(updated));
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
  }

  Future<void> playQueueItemNow(String itemId) async {
    final int index =
        state.queue.indexWhere((QueueItem item) => item.id == itemId);
    if (index == -1) return;
    final QueueItem target = state.queue[index];
    final List<QueueItem> remaining = List<QueueItem>.from(state.queue)
      ..removeAt(index);
    state = state.copyWith(queue: List<QueueItem>.unmodifiable(remaining));
    await _startTrack(target);
  }

  void clearQueue() {
    if (state.queue.isEmpty) return;
    state = state.copyWith(queue: const <QueueItem>[]);
  }

  Future<void> skipToNext() async {
    if (state.queue.isEmpty) {
      await stopAndReturnIdle();
      return;
    }
    final QueueItem next = state.queue.first;
    final List<QueueItem> remaining =
        List<QueueItem>.unmodifiable(state.queue.skip(1));
    state = state.copyWith(queue: remaining);
    await _startTrack(next);
  }

  Future<void> retryCurrentTrack() async {
    final QueueItem? current = state.currentTrack;
    if (current == null) return;
    await _startTrack(current);
  }

  Future<void> restartCurrent() async {
    await _player.seekTo(0);
    await _player.play();
  }

  Future<void> stopAndReturnIdle() async {
    _loadGeneration++;
    _handledEndedGeneration = null;
    state = state.copyWith(
      clearCurrentTrack: true,
      clearResolvedStream: true,
      clearExtractionError: true,
      isResolvingStream: false,
    );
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
      state = state.copyWith(
        currentTrack: current.copyWith(semitoneOffset: clamped),
      );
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
      state = state.copyWith(
        currentTrack: current.copyWith(tempoMultiplier: clamped),
      );
    }
  }

  Future<void> stepTempo(double delta) {
    return setTempo(state.playback.tempo + delta);
  }

  Future<void> resetKeyAndTempo() async {
    await setPitch(0);
    await setTempo(1.0);
  }

  void toggleQrBadge() {
    state = state.copyWith(showQrBadge: !state.showQrBadge);
  }

  void setVocalCut(bool enabled) {
    // TODO(Milestone 4): wire to native VocalRemoverAudioProcessor over MethodChannel.
    final QueueItem? current = state.currentTrack;
    if (current != null) {
      state = state.copyWith(
        currentTrack: current.copyWith(vocalCut: enabled),
      );
    }
  }

  String? triggerSfx(String sfxId) {
    // TODO(Milestone 5): play via native Android SoundPool.
    final String normalized = sfxId.trim().toLowerCase();
    if (!kAllowedSfxIds.contains(normalized)) {
      return null;
    }
    debugPrint('StageController SFX stub triggered: $normalized');
    return normalized;
  }

  Future<void> _startTrack(QueueItem track) async {
    final int generation = ++_loadGeneration;
    _handledEndedGeneration = null;

    state = state.copyWith(
      currentTrack: track,
      isResolvingStream: true,
      clearResolvedStream: true,
      clearExtractionError: true,
    );

    try {
      final StreamExtractorRepository extractor =
          ref.read(streamExtractorProvider);
      final ResolvedStream resolved =
          await extractor.resolveStreams(track.videoId);
      if (generation != _loadGeneration) return;

      await _player.load(
        videoUrl: resolved.videoUrl,
        audioUrl: resolved.audioUrl,
        autoPlay: true,
        semitones: track.semitoneOffset,
        tempo: track.tempoMultiplier,
      );
      if (generation != _loadGeneration) return;

      state = state.copyWith(
        isResolvingStream: false,
        resolvedStream: resolved,
      );
    } catch (e, st) {
      if (generation != _loadGeneration) return;
      state = state.copyWith(
        isResolvingStream: false,
        extractionError: toUserFacingErrorMessage(
          e,
          fallback: 'Could not load this song. Please try again.',
          stackTrace: st,
        ),
      );
    }
  }
}
