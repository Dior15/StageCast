import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/youtube/stream_extractor.dart';
import '../queue/queue_controller.dart';

const String kHomeKaraokeQuery = 'popular karaoke songs';
const String kHomeSongsQuery = 'popular songs official audio';
const int kHomeRailLimit = 12;
const int kHomeFetchLimit = 20;

const int _kMinSingleTrackDurationSec = 90;
const int _kMaxSingleTrackDurationSec = 600;
const int _kMinPreferredResults = 4;

final RegExp _nonSongTitlePattern = RegExp(
  r'\b(karaoke|instrumental|playlist|1\s*hour|nonstop|megamix|slowed|sped\s*up|8d\s*audio|nightcore)\b',
  caseSensitive: false,
);

/// Deduplicates YouTube tracks and prefers standard single-track lengths
/// (`90s..600s`), optionally excluding karaoke/instrumental/mix titles for the
/// Songs shelf. Falls back gracefully if strict filtering yields fewer than 4
/// items so small test fixtures and niche results remain visible.
@visibleForTesting
List<YoutubeTrack> filterHomeShelfTracks(
  List<YoutubeTrack> raw, {
  required bool excludeKaraokeTitles,
  int limit = kHomeRailLimit,
}) {
  final Set<String> seenVideoIds = <String>{};
  final List<YoutubeTrack> deduped = <YoutubeTrack>[];
  for (final YoutubeTrack track in raw) {
    final String id = track.videoId.trim();
    if (id.isEmpty || !seenVideoIds.add(id)) continue;
    deduped.add(track);
  }

  final List<YoutubeTrack> durationFiltered = deduped
      .where(
        (YoutubeTrack t) =>
            t.durationSec == 0 ||
            (t.durationSec >= _kMinSingleTrackDurationSec &&
                t.durationSec <= _kMaxSingleTrackDurationSec),
      )
      .toList(growable: false);

  List<YoutubeTrack> selected;
  if (excludeKaraokeTitles) {
    final List<YoutubeTrack> cleanSongs = durationFiltered
        .where((YoutubeTrack t) => !_nonSongTitlePattern.hasMatch(t.title))
        .toList(growable: false);
    if (cleanSongs.length >= _kMinPreferredResults) {
      selected = cleanSongs;
    } else if (durationFiltered.length >= _kMinPreferredResults) {
      selected = durationFiltered;
    } else {
      selected = deduped;
    }
  } else {
    selected = durationFiltered.length >= _kMinPreferredResults
        ? durationFiltered
        : deduped;
  }

  if (selected.length <= limit) {
    return List<YoutubeTrack>.unmodifiable(selected);
  }
  return List<YoutubeTrack>.unmodifiable(selected.take(limit));
}

/// Immutable state backing the session-cached Karaoke Suggestions and Songs
/// shelves on the Idle Home page.
@immutable
class HomeFeedState {
  const HomeFeedState({
    this.karaokeTracks = const <YoutubeTrack>[],
    this.songTracks = const <YoutubeTrack>[],
    this.isLoadingKaraoke = false,
    this.isLoadingSongs = false,
    this.karaokeError,
    this.songsError,
    this.hasLoadedOnce = false,
  });

  final List<YoutubeTrack> karaokeTracks;
  final List<YoutubeTrack> songTracks;
  final bool isLoadingKaraoke;
  final bool isLoadingSongs;
  final String? karaokeError;
  final String? songsError;
  final bool hasLoadedOnce;

  bool get isAnyLoading => isLoadingKaraoke || isLoadingSongs;

  HomeFeedState copyWith({
    List<YoutubeTrack>? karaokeTracks,
    List<YoutubeTrack>? songTracks,
    bool? isLoadingKaraoke,
    bool? isLoadingSongs,
    String? karaokeError,
    String? songsError,
    bool? hasLoadedOnce,
    bool clearKaraokeError = false,
    bool clearSongsError = false,
  }) {
    return HomeFeedState(
      karaokeTracks: karaokeTracks ?? this.karaokeTracks,
      songTracks: songTracks ?? this.songTracks,
      isLoadingKaraoke: isLoadingKaraoke ?? this.isLoadingKaraoke,
      isLoadingSongs: isLoadingSongs ?? this.isLoadingSongs,
      karaokeError:
          clearKaraokeError ? null : (karaokeError ?? this.karaokeError),
      songsError: clearSongsError ? null : (songsError ?? this.songsError),
      hasLoadedOnce: hasLoadedOnce ?? this.hasLoadedOnce,
    );
  }
}

final homeFeedProvider =
    NotifierProvider<HomeFeedController, HomeFeedState>(HomeFeedController.new);

/// Loads and caches YouTube Karaoke Suggestions and Songs shelves once per
/// session using the existing [StreamExtractorRepository].
class HomeFeedController extends Notifier<HomeFeedState> {
  int _karaokeGeneration = 0;
  int _songsGeneration = 0;
  bool _disposed = false;

  @override
  HomeFeedState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
    });
    return const HomeFeedState();
  }

  /// Fetches both shelves on initial load; subsequent calls are no-ops unless
  /// [refresh] is invoked.
  Future<void> loadIfNeeded() async {
    if (state.hasLoadedOnce || state.isAnyLoading) return;
    state = state.copyWith(hasLoadedOnce: true);
    await Future.wait<void>(<Future<void>>[
      _fetchKaraoke(),
      _fetchSongs(),
    ]);
  }

  /// Forces a fresh reload of both Karaoke Suggestions and Songs shelves.
  Future<void> refresh() async {
    state = state.copyWith(hasLoadedOnce: true);
    await Future.wait<void>(<Future<void>>[
      _fetchKaraoke(),
      _fetchSongs(),
    ]);
  }

  /// Retries only the Karaoke Suggestions shelf.
  Future<void> retryKaraoke() => _fetchKaraoke();

  /// Retries only the Songs shelf.
  Future<void> retrySongs() => _fetchSongs();

  Future<void> _fetchKaraoke() async {
    final int generation = ++_karaokeGeneration;
    if (_disposed) return;
    state = state.copyWith(
      isLoadingKaraoke: true,
      clearKaraokeError: true,
    );

    try {
      final StreamExtractorRepository extractor =
          ref.read(streamExtractorProvider);
      final List<YoutubeTrack> raw = await extractor.search(
        kHomeKaraokeQuery,
        karaokeOnly: true,
        limit: kHomeFetchLimit,
      );
      if (_disposed || generation != _karaokeGeneration) return;
      state = state.copyWith(
        karaokeTracks: filterHomeShelfTracks(
          raw,
          excludeKaraokeTitles: false,
          limit: kHomeRailLimit,
        ),
        isLoadingKaraoke: false,
      );
    } catch (e, st) {
      if (_disposed || generation != _karaokeGeneration) return;
      state = state.copyWith(
        isLoadingKaraoke: false,
        karaokeError: toUserFacingErrorMessage(
          e,
          fallback: 'Could not load karaoke suggestions.',
          stackTrace: st,
        ),
      );
    }
  }

  Future<void> _fetchSongs() async {
    final int generation = ++_songsGeneration;
    if (_disposed) return;
    state = state.copyWith(
      isLoadingSongs: true,
      clearSongsError: true,
    );

    try {
      final StreamExtractorRepository extractor =
          ref.read(streamExtractorProvider);
      final List<YoutubeTrack> raw = await extractor.search(
        kHomeSongsQuery,
        karaokeOnly: false,
        limit: kHomeFetchLimit,
      );
      if (_disposed || generation != _songsGeneration) return;
      state = state.copyWith(
        songTracks: filterHomeShelfTracks(
          raw,
          excludeKaraokeTitles: true,
          limit: kHomeRailLimit,
        ),
        isLoadingSongs: false,
      );
    } catch (e, st) {
      if (_disposed || generation != _songsGeneration) return;
      state = state.copyWith(
        isLoadingSongs: false,
        songsError: toUserFacingErrorMessage(
          e,
          fallback: 'Could not load songs.',
          stackTrace: st,
        ),
      );
    }
  }
}
