import 'package:flutter/foundation.dart';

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

  factory QueueItem.fromTrack(
    YoutubeTrack track, {
    required String id,
    String singerName = 'Host',
    int semitoneOffset = 0,
    double tempoMultiplier = 1.0,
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
    this.resolvedStream,
    this.extractionError,
    this.showQrBadge = true,
    this.hostLocked = false,
  });

  final KaraokePlaybackState playback;
  final QueueItem? currentTrack;
  final List<QueueItem> queue;
  final bool isResolvingStream;
  final ResolvedStream? resolvedStream;
  final String? extractionError;
  final bool showQrBadge;
  final bool hostLocked;

  bool get isIdle => currentTrack == null && !isResolvingStream;
  bool get hasNext => queue.isNotEmpty;

  StageState copyWith({
    KaraokePlaybackState? playback,
    QueueItem? currentTrack,
    List<QueueItem>? queue,
    bool? isResolvingStream,
    ResolvedStream? resolvedStream,
    String? extractionError,
    bool? showQrBadge,
    bool? hostLocked,
    bool clearCurrentTrack = false,
    bool clearResolvedStream = false,
    bool clearExtractionError = false,
  }) {
    return StageState(
      playback: playback ?? this.playback,
      currentTrack:
          clearCurrentTrack ? null : (currentTrack ?? this.currentTrack),
      queue: queue ?? this.queue,
      isResolvingStream: isResolvingStream ?? this.isResolvingStream,
      resolvedStream:
          clearResolvedStream ? null : (resolvedStream ?? this.resolvedStream),
      extractionError:
          clearExtractionError ? null : (extractionError ?? this.extractionError),
      showQrBadge: showQrBadge ?? this.showQrBadge,
      hostLocked: hostLocked ?? this.hostLocked,
    );
  }
}
