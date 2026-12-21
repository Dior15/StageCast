import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/constants.dart';

/// Exception thrown when YouTube stream extraction or dongle-safe selection fails.
class StreamExtractionException implements Exception {
  const StreamExtractionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Lightweight YouTube track metadata suitable for TV search cards and queue items.
@immutable
class YoutubeTrack {
  const YoutubeTrack({
    required this.videoId,
    required this.title,
    required this.channelName,
    required this.durationSec,
    required this.thumbnailUrl,
  });

  final String videoId;
  final String title;
  final String channelName;
  final int durationSec;
  final String thumbnailUrl;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is YoutubeTrack &&
        other.videoId == videoId &&
        other.title == title &&
        other.channelName == channelName &&
        other.durationSec == durationSec &&
        other.thumbnailUrl == thumbnailUrl;
  }

  @override
  int get hashCode =>
      Object.hash(videoId, title, channelName, durationSec, thumbnailUrl);
}

/// Resolved dongle-safe playable streams ready for native Media3 ExoPlayer.
@immutable
class ResolvedStream {
  const ResolvedStream({
    required this.videoId,
    required this.videoUrl,
    required this.audioUrl,
    required this.videoWidth,
    required this.videoHeight,
    required this.fps,
    required this.videoCodec,
    required this.audioCodec,
    required this.audioBitrateBps,
    required this.isMerged,
    required this.extractedAt,
  });

  final String videoId;
  final String videoUrl;
  final String? audioUrl;
  final int videoWidth;
  final int videoHeight;
  final int fps;
  final String videoCodec;
  final String audioCodec;
  final int audioBitrateBps;
  final bool isMerged;
  final DateTime extractedAt;
}

/// Pure-Dart video stream descriptor used by dongle-safe selection logic.
@immutable
class VideoStreamCandidate {
  const VideoStreamCandidate({
    required this.url,
    required this.width,
    required this.height,
    required this.fps,
    required this.codec,
    required this.bitrateBps,
    required this.isMuxed,
  });

  final String url;
  final int width;
  final int height;
  final int fps;
  final String codec;
  final int bitrateBps;
  final bool isMuxed;
}

/// Pure-Dart audio stream descriptor used by dongle-safe selection logic.
@immutable
class AudioStreamCandidate {
  const AudioStreamCandidate({
    required this.url,
    required this.codec,
    required this.bitrateBps,
    required this.isDefaultTrack,
  });

  final String url;
  final String codec;
  final int bitrateBps;
  final bool isDefaultTrack;
}

/// Abstract extraction boundary so YouTube extraction can be swapped or faked
/// in tests without touching UI or queue logic.
abstract class StreamExtractorRepository {
  Future<List<YoutubeTrack>> search(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
  });

  Future<ResolvedStream> resolveStreams(String videoId);
}

final RegExp _karaokeWordPattern = RegExp(r'\bkaraoke\b', caseSensitive: false);

/// Converts an extraction/playback exception into a short, user-facing TV message
/// while logging unexpected raw errors for diagnostics.
String toUserFacingErrorMessage(
  Object error, {
  required String fallback,
  StackTrace? stackTrace,
}) {
  if (error is StreamExtractionException) {
    final String message = error.message.trim();
    return message.isNotEmpty ? message : fallback;
  }
  if (error is PlatformException) {
    debugPrint('PlatformException (${error.code}): ${error.message}\n${stackTrace ?? ''}');
    final String message = error.message?.trim() ?? '';
    return message.isNotEmpty ? message : fallback;
  }
  debugPrint('Unexpected error: $error\n${stackTrace ?? ''}');
  return fallback;
}

/// Returns true only when [rawUrl] is an absolute HTTP(S) URI with a non-empty host.
@visibleForTesting
bool hasValidStreamUrl(String rawUrl) {
  final String trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return false;
  final Uri? uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  final String scheme = uri.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
}

/// Normalizes a search query and optionally appends `karaoke`.
@visibleForTesting
String buildYoutubeSearchQuery(
  String rawQuery, {
  required bool karaokeOnly,
}) {
  final String trimmed = rawQuery.trim();
  if (trimmed.isEmpty) return '';
  if (karaokeOnly && !_karaokeWordPattern.hasMatch(trimmed)) {
    return '$trimmed karaoke';
  }
  return trimmed;
}

/// Returns hardware-decode codec priority for 4K Google TV dongles:
/// H.264 (3) > VP9 (2) > other non-AV1 (1) > AV1 (0).
@visibleForTesting
int videoCodecPriority(String codec) {
  final String normalized = codec.trim().toLowerCase();
  if (normalized.contains('avc1') ||
      normalized.contains('h264') ||
      normalized.contains('h.264')) {
    return 3;
  }
  if (normalized.contains('vp9') || normalized.contains('vp09')) {
    return 2;
  }
  if (normalized.contains('av01') || normalized.contains('av1')) {
    return 0;
  }
  return 1;
}

int _compareVideoCandidates(VideoStreamCandidate a, VideoStreamCandidate b) {
  final int aHw = videoCodecPriority(a.codec) >= 2 ? 1 : 0;
  final int bHw = videoCodecPriority(b.codec) >= 2 ? 1 : 0;
  if (aHw != bHw) return bHw.compareTo(aHw);

  if (a.height != b.height) return b.height.compareTo(a.height);
  if (a.fps != b.fps) return b.fps.compareTo(a.fps);

  final int aCodecPrio = videoCodecPriority(a.codec);
  final int bCodecPrio = videoCodecPriority(b.codec);
  if (aCodecPrio != bCodecPrio) return bCodecPrio.compareTo(aCodecPrio);

  return b.bitrateBps.compareTo(a.bitrateBps);
}

/// Selects dongle-safe (`<= 1080p`, `<= 30fps`) streams preferring H.264/VP9
/// video merged with the highest-bitrate default audio-only stream.
/// Falls back to a compliant muxed stream if no adaptive pair is available.
@visibleForTesting
ResolvedStream selectDongleSafeStreams({
  required String videoId,
  required List<VideoStreamCandidate> videoOnlyStreams,
  required List<AudioStreamCandidate> audioOnlyStreams,
  List<VideoStreamCandidate> muxedStreams = const <VideoStreamCandidate>[],
  DateTime? now,
}) {
  final DateTime extractedAt = now ?? DateTime.now();

  final List<VideoStreamCandidate> eligibleVideo = videoOnlyStreams
      .where(
        (VideoStreamCandidate s) =>
            s.height > 0 &&
            s.height <= kMaxVideoHeight &&
            s.fps <= kMaxVideoFps &&
            hasValidStreamUrl(s.url),
      )
      .toList()
    ..sort(_compareVideoCandidates);

  final List<AudioStreamCandidate> validAudio = audioOnlyStreams
      .where((AudioStreamCandidate s) => hasValidStreamUrl(s.url))
      .toList();
  final List<AudioStreamCandidate> defaultAudio =
      validAudio.where((AudioStreamCandidate s) => s.isDefaultTrack).toList();
  final List<AudioStreamCandidate> audioPool =
      defaultAudio.isNotEmpty ? defaultAudio : validAudio;
  audioPool.sort(
    (AudioStreamCandidate a, AudioStreamCandidate b) =>
        b.bitrateBps.compareTo(a.bitrateBps),
  );

  if (eligibleVideo.isNotEmpty && audioPool.isNotEmpty) {
    final VideoStreamCandidate video = eligibleVideo.first;
    final AudioStreamCandidate audio = audioPool.first;
    return ResolvedStream(
      videoId: videoId,
      videoUrl: video.url.trim(),
      audioUrl: audio.url.trim(),
      videoWidth: video.width,
      videoHeight: video.height,
      fps: video.fps,
      videoCodec: video.codec,
      audioCodec: audio.codec,
      audioBitrateBps: audio.bitrateBps,
      isMerged: true,
      extractedAt: extractedAt,
    );
  }

  final List<VideoStreamCandidate> eligibleMuxed = muxedStreams
      .where(
        (VideoStreamCandidate s) =>
            s.height > 0 &&
            s.height <= kMaxVideoHeight &&
            s.fps <= kMaxVideoFps &&
            hasValidStreamUrl(s.url),
      )
      .toList()
    ..sort(_compareVideoCandidates);

  if (eligibleMuxed.isNotEmpty) {
    final VideoStreamCandidate muxed = eligibleMuxed.first;
    return ResolvedStream(
      videoId: videoId,
      videoUrl: muxed.url.trim(),
      audioUrl: null,
      videoWidth: muxed.width,
      videoHeight: muxed.height,
      fps: muxed.fps,
      videoCodec: muxed.codec,
      audioCodec: 'muxed',
      audioBitrateBps: muxed.bitrateBps,
      isMerged: false,
      extractedAt: extractedAt,
    );
  }

  throw StreamExtractionException(
    'No compatible (<= ${kMaxVideoHeight}p ${kMaxVideoFps}fps) stream is available for this video.',
  );
}

/// YouTube extraction implementation backed by native Kotlin NewPipeExtractor
/// over a [MethodChannel]. Extraction runs off the UI thread on a small daemon
/// thread pool in Android so Dart keeps zero idle extractor heap on 2 GB dongles.
class NewPipeStreamExtractor implements StreamExtractorRepository {
  const NewPipeStreamExtractor({
    MethodChannel methodChannel = const MethodChannel(kExtractorMethodChannel),
  }) : _methodChannel = methodChannel;

  final MethodChannel _methodChannel;

  @override
  Future<List<YoutubeTrack>> search(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
  }) async {
    final String effectiveQuery = buildYoutubeSearchQuery(
      query,
      karaokeOnly: karaokeOnly,
    );
    if (effectiveQuery.isEmpty) {
      return const <YoutubeTrack>[];
    }

    try {
      final List<Object?>? rawResults =
          await _methodChannel.invokeListMethod<Object?>(
        'search',
        <String, Object?>{
          'query': effectiveQuery,
          'limit': limit,
        },
      );
      if (rawResults == null) return const <YoutubeTrack>[];

      final List<YoutubeTrack> tracks = <YoutubeTrack>[];
      for (final Object? entry in rawResults) {
        if (entry is! Map<Object?, Object?>) continue;
        final String videoId = (entry['videoId'] as String?)?.trim() ?? '';
        if (videoId.isEmpty) continue;
        tracks.add(
          YoutubeTrack(
            videoId: videoId,
            title: (entry['title'] as String?) ?? '',
            channelName: (entry['channelName'] as String?) ?? '',
            durationSec: (entry['durationSec'] as num?)?.toInt() ?? 0,
            thumbnailUrl: (entry['thumbnailUrl'] as String?) ?? '',
          ),
        );
      }
      return List<YoutubeTrack>.unmodifiable(tracks);
    } on PlatformException catch (e) {
      throw StreamExtractionException(
        e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : 'YouTube search failed.',
      );
    } on MissingPluginException {
      throw const StreamExtractionException(
        'Native NewPipeExtractor is only available on Android.',
      );
    }
  }

  @override
  Future<ResolvedStream> resolveStreams(String videoId) async {
    final String normalizedId = videoId.trim();
    if (normalizedId.isEmpty) {
      throw const StreamExtractionException('videoId must not be empty');
    }

    try {
      final Map<Object?, Object?>? payload =
          await _methodChannel.invokeMapMethod<Object?, Object?>(
        'resolveStreams',
        <String, Object?>{'videoId': normalizedId},
      );
      if (payload == null) {
        throw StreamExtractionException(
          'No stream manifest returned for video $normalizedId.',
        );
      }

      return selectDongleSafeStreams(
        videoId: normalizedId,
        videoOnlyStreams: _parseVideoCandidates(
          payload['videoOnly'],
          isMuxed: false,
        ),
        audioOnlyStreams: _parseAudioCandidates(payload['audioOnly']),
        muxedStreams: _parseVideoCandidates(
          payload['muxed'],
          isMuxed: true,
        ),
      );
    } on StreamExtractionException {
      rethrow;
    } on PlatformException catch (e) {
      throw StreamExtractionException(
        e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : 'Could not resolve playable streams for video $normalizedId.',
      );
    } on MissingPluginException {
      throw const StreamExtractionException(
        'Native NewPipeExtractor is only available on Android.',
      );
    }
  }

  static List<VideoStreamCandidate> _parseVideoCandidates(
    Object? rawList, {
    required bool isMuxed,
  }) {
    if (rawList is! List<Object?>) return const <VideoStreamCandidate>[];
    final List<VideoStreamCandidate> parsed = <VideoStreamCandidate>[];
    for (final Object? entry in rawList) {
      if (entry is! Map<Object?, Object?>) continue;
      final String url = (entry['url'] as String?)?.trim() ?? '';
      parsed.add(
        VideoStreamCandidate(
          url: url,
          width: (entry['width'] as num?)?.toInt() ?? 0,
          height: (entry['height'] as num?)?.toInt() ?? 0,
          fps: (entry['fps'] as num?)?.toInt() ?? 30,
          codec: (entry['codec'] as String?) ?? '',
          bitrateBps: (entry['bitrateBps'] as num?)?.toInt() ?? 0,
          isMuxed: isMuxed,
        ),
      );
    }
    return parsed;
  }

  static List<AudioStreamCandidate> _parseAudioCandidates(Object? rawList) {
    if (rawList is! List<Object?>) return const <AudioStreamCandidate>[];
    final List<AudioStreamCandidate> parsed = <AudioStreamCandidate>[];
    for (final Object? entry in rawList) {
      if (entry is! Map<Object?, Object?>) continue;
      final String url = (entry['url'] as String?)?.trim() ?? '';
      parsed.add(
        AudioStreamCandidate(
          url: url,
          codec: (entry['codec'] as String?) ?? '',
          bitrateBps: (entry['bitrateBps'] as num?)?.toInt() ?? 0,
          isDefaultTrack: entry['isDefaultTrack'] as bool? ?? true,
        ),
      );
    }
    return parsed;
  }
}
