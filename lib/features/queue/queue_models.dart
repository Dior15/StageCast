import 'package:flutter/foundation.dart';

import '../../core/constants.dart';
import '../../data/db/app_database.dart';
import '../../data/lyrics/lrclib_client.dart';
import '../../data/youtube/stream_extractor.dart';
import '../../player/karaoke_player_controller.dart';

/// Immutable queued karaoke item aligned with API Contract & Drift schema
/// fields so Milestones 3 & 4 can serialize/persist directly.
@immutable
class QueueItem {
  const QueueItem({
    required this.id,
    required this.videoId,
    required this.title,
    required this.channelName,
    required this.durationSec,
    required this.thumbnailUrl,
    this.singerName = 'Host',
    this.semitoneOffset = 0,
    this.tempoMultiplier = 1.0,
    this.vocalCut = false,
    this.vocalVolume = kDefaultVocalCutVolume,
    this.lyricsEnabled = false,
  });

  final String id;
  final String videoId;
  final String title;
  final String channelName;
  final int durationSec;
  final String thumbnailUrl;
  final String singerName;
  final int semitoneOffset;
  final double tempoMultiplier;
  final bool vocalCut;
  final double vocalVolume;
  final bool lyricsEnabled;

  /// Effective lead vocal level (`1.0` when Vocal Cut is bypassed/OFF).
  double get effectiveVocalVolume => vocalCut ? vocalVolume : kMaxVocalVolume;

  factory QueueItem.fromTrack(
    YoutubeTrack track, {
    required String id,
    String singerName = 'Host',
    int semitoneOffset = 0,
    double tempoMultiplier = 1.0,
    bool vocalCut = false,
    double vocalVolume = kDefaultVocalCutVolume,
    bool lyricsEnabled = false,
  }) {
    return QueueItem(
      id: id,
      videoId: track.videoId,
      title: track.title,
      channelName: track.channelName,
      durationSec: track.durationSec,
      thumbnailUrl: track.thumbnailUrl,
      singerName: singerName,
      semitoneOffset: semitoneOffset,
      tempoMultiplier: tempoMultiplier,
      vocalCut: vocalCut,
      vocalVolume: vocalVolume,
      lyricsEnabled: lyricsEnabled,
    );
  }

  QueueItem copyWith({
    String? id,
    String? videoId,
    String? title,
    String? channelName,
    int? durationSec,
    String? thumbnailUrl,
    String? singerName,
    int? semitoneOffset,
    double? tempoMultiplier,
    bool? vocalCut,
    double? vocalVolume,
    bool? lyricsEnabled,
  }) {
    return QueueItem(
      id: id ?? this.id,
      videoId: videoId ?? this.videoId,
      title: title ?? this.title,
      channelName: channelName ?? this.channelName,
      durationSec: durationSec ?? this.durationSec,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      singerName: singerName ?? this.singerName,
      semitoneOffset: semitoneOffset ?? this.semitoneOffset,
      tempoMultiplier: tempoMultiplier ?? this.tempoMultiplier,
      vocalCut: vocalCut ?? this.vocalCut,
      vocalVolume: vocalVolume ?? this.vocalVolume,
      lyricsEnabled: lyricsEnabled ?? this.lyricsEnabled,
    );
  }
}

/// Smart outro transition banner state emitted after sustained silence.
@immutable
class OutroTransition {
  const OutroTransition({
    required this.nextTrack,
    required this.remainingSeconds,
  });

  final QueueItem nextTrack;
  final int remainingSeconds;

  OutroTransition copyWith({
    QueueItem? nextTrack,
    int? remainingSeconds,
  }) {
    return OutroTransition(
      nextTrack: nextTrack ?? this.nextTrack,
      remainingSeconds: remainingSeconds ?? this.remainingSeconds,
    );
  }
}

/// Combined playback, queue, and extraction state for StageCast TV.
@immutable
class StageState {
  const StageState({
    this.playback = KaraokePlaybackState.initial,
    this.currentTrack,
    this.queue = const <QueueItem>[],
    this.isResolvingStream = false,
    this.isRecoveringStream = false,
    this.isNextTrackPreloaded = false,
    this.resolvedStream,
    this.extractionError,
    this.outroTransition,
    this.showQrBadge = true,
    this.hostLocked = false,
    this.hostPin,
    this.activeLyrics,
    this.isLoadingLyrics = false,
    this.recentFavorites = const <RecentFavorite>[],
  });

  final KaraokePlaybackState playback;
  final QueueItem? currentTrack;
  final List<QueueItem> queue;
  final bool isResolvingStream;
  final bool isRecoveringStream;
  final bool isNextTrackPreloaded;
  final ResolvedStream? resolvedStream;
  final String? extractionError;
  final OutroTransition? outroTransition;
  final bool showQrBadge;
  final bool hostLocked;
  final String? hostPin;
  final SyncedLyrics? activeLyrics;
  final bool isLoadingLyrics;
  final List<RecentFavorite> recentFavorites;

  bool get isIdle => currentTrack == null && !isResolvingStream;
  bool get hasNext => queue.isNotEmpty;
  bool get hasHostPin => hostPin != null && hostPin!.length == 4;
  bool get lyricsAvailable =>
      activeLyrics != null && activeLyrics!.lines.isNotEmpty;

  StageState copyWith({
    KaraokePlaybackState? playback,
    QueueItem? currentTrack,
    List<QueueItem>? queue,
    bool? isResolvingStream,
    bool? isRecoveringStream,
    bool? isNextTrackPreloaded,
    ResolvedStream? resolvedStream,
    String? extractionError,
    OutroTransition? outroTransition,
    bool? showQrBadge,
    bool? hostLocked,
    String? hostPin,
    SyncedLyrics? activeLyrics,
    bool? isLoadingLyrics,
    List<RecentFavorite>? recentFavorites,
    bool clearCurrentTrack = false,
    bool clearResolvedStream = false,
    bool clearExtractionError = false,
    bool clearOutroTransition = false,
    bool clearHostPin = false,
    bool clearActiveLyrics = false,
  }) {
    return StageState(
      playback: playback ?? this.playback,
      currentTrack:
          clearCurrentTrack ? null : (currentTrack ?? this.currentTrack),
      queue: queue ?? this.queue,
      isResolvingStream: isResolvingStream ?? this.isResolvingStream,
      isRecoveringStream: isRecoveringStream ?? this.isRecoveringStream,
      isNextTrackPreloaded: isNextTrackPreloaded ?? this.isNextTrackPreloaded,
      resolvedStream:
          clearResolvedStream ? null : (resolvedStream ?? this.resolvedStream),
      extractionError:
          clearExtractionError ? null : (extractionError ?? this.extractionError),
      outroTransition: clearOutroTransition
          ? null
          : (outroTransition ?? this.outroTransition),
      showQrBadge: showQrBadge ?? this.showQrBadge,
      hostLocked: hostLocked ?? this.hostLocked,
      hostPin: clearHostPin ? null : (hostPin ?? this.hostPin),
      activeLyrics:
          clearActiveLyrics ? null : (activeLyrics ?? this.activeLyrics),
      isLoadingLyrics: isLoadingLyrics ?? this.isLoadingLyrics,
      recentFavorites: recentFavorites ?? this.recentFavorites,
    );
  }
}
