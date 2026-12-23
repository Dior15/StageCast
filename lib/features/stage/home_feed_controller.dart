import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/app_database.dart';
import '../../data/youtube/stream_extractor.dart';
import '../queue/queue_controller.dart';

const String kHomeKaraokeQuery = 'popular karaoke songs';
const String kHomeSongsQuery = 'popular songs official audio';
const int kHomeRailLimit = 12;
const int kHomeFetchLimit = 20;
const int kHomeMaxShelfItems = 60;

const int _kMaxExtraPagesPerLoad = 1;
const int _kMinSingleTrackDurationSec = 90;
const int _kMaxSingleTrackDurationSec = 600;
const int _kMinPreferredResults = 4;

final RegExp _nonSongTitlePattern = RegExp(
  r'\b(karaoke|instrumental|playlist|1\s*hour|nonstop|megamix|slowed|sped\s*up|8d\s*audio|nightcore)\b',
  caseSensitive: false,
);

/// Deduplicates YouTube tracks, strictly excludes [excludeVideoIds], and prefers
/// standard single-track lengths (`90s..600s`), optionally excluding
/// karaoke/instrumental/mix titles for the Songs shelf. Falls back gracefully
/// if strict filtering yields fewer than 4 items so small test fixtures and
/// niche results remain visible, while never re-adding excluded video IDs.
@visibleForTesting
List<YoutubeTrack> filterHomeShelfTracks(
  List<YoutubeTrack> raw, {
  required bool excludeKaraokeTitles,
  int limit = kHomeRailLimit,
  Set<String> excludeVideoIds = const <String>{},
}) {
  final Set<String> seenVideoIds = <String>{};
  final List<YoutubeTrack> deduped = <YoutubeTrack>[];
  for (final YoutubeTrack track in raw) {
    final String id = track.videoId.trim();
    if (id.isEmpty ||
        excludeVideoIds.contains(id) ||
        !seenVideoIds.add(id)) {
      continue;
    }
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
    this.karaokeVisibleLimit = kHomeRailLimit,
    this.songsVisibleLimit = kHomeRailLimit,
    this.karaokeNextPageToken,
    this.songsNextPageToken,
    this.isLoadingKaraoke = false,
    this.isLoadingSongs = false,
    this.isLoadingMoreKaraoke = false,
    this.isLoadingMoreSongs = false,
    this.karaokeError,
    this.songsError,
    this.karaokeLoadMoreError,
    this.songsLoadMoreError,
    this.hasLoadedOnce = false,
  });

  final List<YoutubeTrack> karaokeTracks;
  final List<YoutubeTrack> songTracks;
  final int karaokeVisibleLimit;
  final int songsVisibleLimit;
  final String? karaokeNextPageToken;
  final String? songsNextPageToken;
  final bool isLoadingKaraoke;
  final bool isLoadingSongs;
  final bool isLoadingMoreKaraoke;
  final bool isLoadingMoreSongs;
  final String? karaokeError;
  final String? songsError;
  final String? karaokeLoadMoreError;
  final String? songsLoadMoreError;
  final bool hasLoadedOnce;

  bool get isAnyLoading => isLoadingKaraoke || isLoadingSongs;

  List<YoutubeTrack> visibleKaraokeTracks(Set<String> recentVideoIds) {
    return _visibleTracks(karaokeTracks, recentVideoIds, karaokeVisibleLimit);
  }

  List<YoutubeTrack> visibleSongTracks(Set<String> recentVideoIds) {
    return _visibleTracks(songTracks, recentVideoIds, songsVisibleLimit);
  }

  bool canLoadMoreKaraoke(Set<String> recentVideoIds) {
    return _canLoadMore(
      tracks: karaokeTracks,
      recentVideoIds: recentVideoIds,
      visibleLimit: karaokeVisibleLimit,
      nextPageToken: karaokeNextPageToken,
    );
  }

  bool canLoadMoreSongs(Set<String> recentVideoIds) {
    return _canLoadMore(
      tracks: songTracks,
      recentVideoIds: recentVideoIds,
      visibleLimit: songsVisibleLimit,
      nextPageToken: songsNextPageToken,
    );
  }

  static List<YoutubeTrack> _visibleTracks(
    List<YoutubeTrack> tracks,
    Set<String> recentVideoIds,
    int visibleLimit,
  ) {
    final int cap = visibleLimit.clamp(0, kHomeMaxShelfItems);
    if (cap == 0 || tracks.isEmpty) {
      return const <YoutubeTrack>[];
    }
    final Iterable<YoutubeTrack> eligible = recentVideoIds.isEmpty
        ? tracks
        : tracks.where((YoutubeTrack t) => !recentVideoIds.contains(t.videoId));
    return List<YoutubeTrack>.unmodifiable(eligible.take(cap));
  }

  static bool _canLoadMore({
    required List<YoutubeTrack> tracks,
    required Set<String> recentVideoIds,
    required int visibleLimit,
    required String? nextPageToken,
  }) {
    final int cap = visibleLimit.clamp(0, kHomeMaxShelfItems);
    if (cap >= kHomeMaxShelfItems) return false;
    final int nonRecentCount = recentVideoIds.isEmpty
        ? tracks.length
        : tracks
            .where((YoutubeTrack t) => !recentVideoIds.contains(t.videoId))
            .length;
    if (nonRecentCount > cap) return true;
    return nextPageToken != null && nextPageToken.isNotEmpty;
  }

  HomeFeedState copyWith({
    List<YoutubeTrack>? karaokeTracks,
    List<YoutubeTrack>? songTracks,
    int? karaokeVisibleLimit,
    int? songsVisibleLimit,
    String? karaokeNextPageToken,
    String? songsNextPageToken,
    bool? isLoadingKaraoke,
    bool? isLoadingSongs,
    bool? isLoadingMoreKaraoke,
    bool? isLoadingMoreSongs,
    String? karaokeError,
    String? songsError,
    String? karaokeLoadMoreError,
    String? songsLoadMoreError,
    bool? hasLoadedOnce,
    bool clearKaraokeNextPageToken = false,
    bool clearSongsNextPageToken = false,
    bool clearKaraokeError = false,
    bool clearSongsError = false,
    bool clearKaraokeLoadMoreError = false,
    bool clearSongsLoadMoreError = false,
  }) {
    return HomeFeedState(
      karaokeTracks: karaokeTracks ?? this.karaokeTracks,
      songTracks: songTracks ?? this.songTracks,
      karaokeVisibleLimit: karaokeVisibleLimit ?? this.karaokeVisibleLimit,
      songsVisibleLimit: songsVisibleLimit ?? this.songsVisibleLimit,
      karaokeNextPageToken: clearKaraokeNextPageToken
          ? null
          : (karaokeNextPageToken ?? this.karaokeNextPageToken),
      songsNextPageToken: clearSongsNextPageToken
          ? null
          : (songsNextPageToken ?? this.songsNextPageToken),
      isLoadingKaraoke: isLoadingKaraoke ?? this.isLoadingKaraoke,
      isLoadingSongs: isLoadingSongs ?? this.isLoadingSongs,
      isLoadingMoreKaraoke: isLoadingMoreKaraoke ?? this.isLoadingMoreKaraoke,
      isLoadingMoreSongs: isLoadingMoreSongs ?? this.isLoadingMoreSongs,
      karaokeError:
          clearKaraokeError ? null : (karaokeError ?? this.karaokeError),
      songsError: clearSongsError ? null : (songsError ?? this.songsError),
      karaokeLoadMoreError: clearKaraokeLoadMoreError
          ? null
          : (karaokeLoadMoreError ?? this.karaokeLoadMoreError),
      songsLoadMoreError: clearSongsLoadMoreError
          ? null
          : (songsLoadMoreError ?? this.songsLoadMoreError),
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

  Set<String> _currentRecentVideoIds() {
    final List<RecentFavorite> favorites =
        ref.read(stageControllerProvider).recentFavorites;
    if (favorites.isEmpty) return const <String>{};
    return favorites
        .map((RecentFavorite fav) => fav.videoId.trim())
        .where((String id) => id.isNotEmpty)
        .toSet();
  }

  static int _countNonRecent(
    List<YoutubeTrack> tracks,
    Set<String> recentVideoIds,
  ) {
    if (recentVideoIds.isEmpty) return tracks.length;
    int count = 0;
    for (final YoutubeTrack track in tracks) {
      if (!recentVideoIds.contains(track.videoId)) {
        count++;
      }
    }
    return count;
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

  /// Loads up to [kHomeRailLimit] more non-recent Karaoke Suggestions tracks.
  Future<void> loadMoreKaraoke() async {
    if (_disposed ||
        state.isLoadingKaraoke ||
        state.isLoadingMoreKaraoke ||
        state.karaokeVisibleLimit >= kHomeMaxShelfItems) {
      return;
    }
    final Set<String> recentIds = _currentRecentVideoIds();
    final int targetLimit = (state.karaokeVisibleLimit + kHomeRailLimit)
        .clamp(kHomeRailLimit, kHomeMaxShelfItems);
    final int bufferedNonRecent =
        _countNonRecent(state.karaokeTracks, recentIds);

    if (bufferedNonRecent >= targetLimit) {
      state = state.copyWith(
        karaokeVisibleLimit: targetLimit,
        clearKaraokeLoadMoreError: true,
      );
      return;
    }

    final String? pageToken = state.karaokeNextPageToken;
    if (pageToken == null || pageToken.isEmpty) {
      if (bufferedNonRecent > state.karaokeVisibleLimit) {
        state = state.copyWith(
          karaokeVisibleLimit: targetLimit,
          clearKaraokeLoadMoreError: true,
        );
      }
      return;
    }

    final int generation = ++_karaokeGeneration;
    final List<YoutubeTrack> accumulated =
        List<YoutubeTrack>.of(state.karaokeTracks);
    final Set<String> existingIds =
        accumulated.map((YoutubeTrack t) => t.videoId).toSet();
    final int nonRecentBefore = bufferedNonRecent;

    state = state.copyWith(
      isLoadingMoreKaraoke: true,
      clearKaraokeLoadMoreError: true,
    );

    try {
      final StreamExtractorRepository extractor =
          ref.read(streamExtractorProvider);
      String? nextToken = pageToken;
      int extraPagesFetched = 0;
      bool fetchedAtLeastOnePage = false;

      while (nextToken != null && nextToken.isNotEmpty) {
        final YoutubeSearchPage page;
        if (!fetchedAtLeastOnePage) {
          page = await extractor.searchPage(
            kHomeKaraokeQuery,
            karaokeOnly: true,
            limit: kHomeFetchLimit,
            pageToken: nextToken,
          );
          fetchedAtLeastOnePage = true;
        } else {
          try {
            page = await extractor.searchPage(
              kHomeKaraokeQuery,
              karaokeOnly: true,
              limit: kHomeFetchLimit,
              pageToken: nextToken,
            );
          } catch (_) {
            break;
          }
        }
        if (_disposed || generation != _karaokeGeneration) return;

        final List<YoutubeTrack> filtered = filterHomeShelfTracks(
          page.tracks,
          excludeKaraokeTitles: false,
          limit: kHomeMaxShelfItems,
          excludeVideoIds: existingIds,
        );
        for (final YoutubeTrack track in filtered) {
          if (accumulated.length >= kHomeMaxShelfItems) break;
          if (existingIds.add(track.videoId)) {
            accumulated.add(track);
          }
        }
        nextToken = page.hasMore ? page.nextPageToken : null;

        final int nonRecentNow = _countNonRecent(accumulated, recentIds);
        final int gainedNonRecent = nonRecentNow - nonRecentBefore;
        if (accumulated.length >= kHomeMaxShelfItems ||
            nonRecentNow >= targetLimit ||
            nextToken == null ||
            extraPagesFetched >= _kMaxExtraPagesPerLoad ||
            gainedNonRecent >= kHomeRailLimit) {
          break;
        }
        extraPagesFetched++;
      }

      if (_disposed || generation != _karaokeGeneration) return;
      state = state.copyWith(
        karaokeTracks: List<YoutubeTrack>.unmodifiable(accumulated),
        karaokeVisibleLimit: targetLimit,
        karaokeNextPageToken: nextToken,
        clearKaraokeNextPageToken: nextToken == null,
        isLoadingMoreKaraoke: false,
      );
    } catch (e, st) {
      if (_disposed || generation != _karaokeGeneration) return;
      state = state.copyWith(
        isLoadingMoreKaraoke: false,
        karaokeLoadMoreError: toUserFacingErrorMessage(
          e,
          fallback: 'Could not load more karaoke suggestions.',
          stackTrace: st,
        ),
      );
    }
  }

  /// Loads up to [kHomeRailLimit] more non-recent Songs tracks.
  Future<void> loadMoreSongs() async {
    if (_disposed ||
        state.isLoadingSongs ||
        state.isLoadingMoreSongs ||
        state.songsVisibleLimit >= kHomeMaxShelfItems) {
      return;
    }
    final Set<String> recentIds = _currentRecentVideoIds();
    final int targetLimit = (state.songsVisibleLimit + kHomeRailLimit)
        .clamp(kHomeRailLimit, kHomeMaxShelfItems);
    final int bufferedNonRecent = _countNonRecent(state.songTracks, recentIds);

    if (bufferedNonRecent >= targetLimit) {
      state = state.copyWith(
        songsVisibleLimit: targetLimit,
        clearSongsLoadMoreError: true,
      );
      return;
    }

    final String? pageToken = state.songsNextPageToken;
    if (pageToken == null || pageToken.isEmpty) {
      if (bufferedNonRecent > state.songsVisibleLimit) {
        state = state.copyWith(
          songsVisibleLimit: targetLimit,
          clearSongsLoadMoreError: true,
        );
      }
      return;
    }

    final int generation = ++_songsGeneration;
    final List<YoutubeTrack> accumulated =
        List<YoutubeTrack>.of(state.songTracks);
    final Set<String> existingIds =
        accumulated.map((YoutubeTrack t) => t.videoId).toSet();
    final int nonRecentBefore = bufferedNonRecent;

    state = state.copyWith(
      isLoadingMoreSongs: true,
      clearSongsLoadMoreError: true,
    );

    try {
      final StreamExtractorRepository extractor =
          ref.read(streamExtractorProvider);
      String? nextToken = pageToken;
      int extraPagesFetched = 0;
      bool fetchedAtLeastOnePage = false;

      while (nextToken != null && nextToken.isNotEmpty) {
        final YoutubeSearchPage page;
        if (!fetchedAtLeastOnePage) {
          page = await extractor.searchPage(
            kHomeSongsQuery,
            karaokeOnly: false,
            limit: kHomeFetchLimit,
            pageToken: nextToken,
          );
          fetchedAtLeastOnePage = true;
        } else {
          try {
            page = await extractor.searchPage(
              kHomeSongsQuery,
              karaokeOnly: false,
              limit: kHomeFetchLimit,
              pageToken: nextToken,
            );
          } catch (_) {
            break;
          }
        }
        if (_disposed || generation != _songsGeneration) return;

        final List<YoutubeTrack> filtered = filterHomeShelfTracks(
          page.tracks,
          excludeKaraokeTitles: true,
          limit: kHomeMaxShelfItems,
          excludeVideoIds: existingIds,
        );
        for (final YoutubeTrack track in filtered) {
          if (accumulated.length >= kHomeMaxShelfItems) break;
          if (existingIds.add(track.videoId)) {
            accumulated.add(track);
          }
        }
        nextToken = page.hasMore ? page.nextPageToken : null;

        final int nonRecentNow = _countNonRecent(accumulated, recentIds);
        final int gainedNonRecent = nonRecentNow - nonRecentBefore;
        if (accumulated.length >= kHomeMaxShelfItems ||
            nonRecentNow >= targetLimit ||
            nextToken == null ||
            extraPagesFetched >= _kMaxExtraPagesPerLoad ||
            gainedNonRecent >= kHomeRailLimit) {
          break;
        }
        extraPagesFetched++;
      }

      if (_disposed || generation != _songsGeneration) return;
      state = state.copyWith(
        songTracks: List<YoutubeTrack>.unmodifiable(accumulated),
        songsVisibleLimit: targetLimit,
        songsNextPageToken: nextToken,
        clearSongsNextPageToken: nextToken == null,
        isLoadingMoreSongs: false,
      );
    } catch (e, st) {
      if (_disposed || generation != _songsGeneration) return;
      state = state.copyWith(
        isLoadingMoreSongs: false,
        songsLoadMoreError: toUserFacingErrorMessage(
          e,
          fallback: 'Could not load more songs.',
          stackTrace: st,
        ),
      );
    }
  }

  Future<void> _fetchKaraoke() async {
    final int generation = ++_karaokeGeneration;
    if (_disposed) return;
    state = state.copyWith(
      karaokeVisibleLimit: kHomeRailLimit,
      isLoadingKaraoke: true,
      isLoadingMoreKaraoke: false,
      clearKaraokeError: true,
      clearKaraokeLoadMoreError: true,
      clearKaraokeNextPageToken: true,
    );

    try {
      final StreamExtractorRepository extractor =
          ref.read(streamExtractorProvider);
      final Set<String> recentIds = _currentRecentVideoIds();
      final YoutubeSearchPage firstPage = await extractor.searchPage(
        kHomeKaraokeQuery,
        karaokeOnly: true,
        limit: kHomeFetchLimit,
      );
      if (_disposed || generation != _karaokeGeneration) return;

      final List<YoutubeTrack> accumulated = List<YoutubeTrack>.of(
        filterHomeShelfTracks(
          firstPage.tracks,
          excludeKaraokeTitles: false,
          limit: kHomeMaxShelfItems,
        ),
      );
      final Set<String> existingIds =
          accumulated.map((YoutubeTrack t) => t.videoId).toSet();
      String? nextToken = firstPage.hasMore ? firstPage.nextPageToken : null;

      int extraPagesFetched = 0;
      while (recentIds.isNotEmpty &&
          accumulated.length > _countNonRecent(accumulated, recentIds) &&
          _countNonRecent(accumulated, recentIds) < kHomeRailLimit &&
          nextToken != null &&
          nextToken.isNotEmpty &&
          extraPagesFetched < _kMaxExtraPagesPerLoad) {
        final YoutubeSearchPage page;
        try {
          page = await extractor.searchPage(
            kHomeKaraokeQuery,
            karaokeOnly: true,
            limit: kHomeFetchLimit,
            pageToken: nextToken,
          );
        } catch (_) {
          break;
        }
        if (_disposed || generation != _karaokeGeneration) return;

        final List<YoutubeTrack> filtered = filterHomeShelfTracks(
          page.tracks,
          excludeKaraokeTitles: false,
          limit: kHomeMaxShelfItems,
          excludeVideoIds: existingIds,
        );
        for (final YoutubeTrack track in filtered) {
          if (accumulated.length >= kHomeMaxShelfItems) break;
          if (existingIds.add(track.videoId)) {
            accumulated.add(track);
          }
        }
        nextToken = page.hasMore ? page.nextPageToken : null;
        extraPagesFetched++;
      }

      if (_disposed || generation != _karaokeGeneration) return;
      state = state.copyWith(
        karaokeTracks: List<YoutubeTrack>.unmodifiable(accumulated),
        karaokeNextPageToken: nextToken,
        clearKaraokeNextPageToken: nextToken == null,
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
      songsVisibleLimit: kHomeRailLimit,
      isLoadingSongs: true,
      isLoadingMoreSongs: false,
      clearSongsError: true,
      clearSongsLoadMoreError: true,
      clearSongsNextPageToken: true,
    );

    try {
      final StreamExtractorRepository extractor =
          ref.read(streamExtractorProvider);
      final Set<String> recentIds = _currentRecentVideoIds();
      final YoutubeSearchPage firstPage = await extractor.searchPage(
        kHomeSongsQuery,
        karaokeOnly: false,
        limit: kHomeFetchLimit,
      );
      if (_disposed || generation != _songsGeneration) return;

      final List<YoutubeTrack> accumulated = List<YoutubeTrack>.of(
        filterHomeShelfTracks(
          firstPage.tracks,
          excludeKaraokeTitles: true,
          limit: kHomeMaxShelfItems,
        ),
      );
      final Set<String> existingIds =
          accumulated.map((YoutubeTrack t) => t.videoId).toSet();
      String? nextToken = firstPage.hasMore ? firstPage.nextPageToken : null;

      int extraPagesFetched = 0;
      while (recentIds.isNotEmpty &&
          accumulated.length > _countNonRecent(accumulated, recentIds) &&
          _countNonRecent(accumulated, recentIds) < kHomeRailLimit &&
          nextToken != null &&
          nextToken.isNotEmpty &&
          extraPagesFetched < _kMaxExtraPagesPerLoad) {
        final YoutubeSearchPage page;
        try {
          page = await extractor.searchPage(
            kHomeSongsQuery,
            karaokeOnly: false,
            limit: kHomeFetchLimit,
            pageToken: nextToken,
          );
        } catch (_) {
          break;
        }
        if (_disposed || generation != _songsGeneration) return;

        final List<YoutubeTrack> filtered = filterHomeShelfTracks(
          page.tracks,
          excludeKaraokeTitles: true,
          limit: kHomeMaxShelfItems,
          excludeVideoIds: existingIds,
        );
        for (final YoutubeTrack track in filtered) {
          if (accumulated.length >= kHomeMaxShelfItems) break;
          if (existingIds.add(track.videoId)) {
            accumulated.add(track);
          }
        }
        nextToken = page.hasMore ? page.nextPageToken : null;
        extraPagesFetched++;
      }

      if (_disposed || generation != _songsGeneration) return;
      state = state.copyWith(
        songTracks: List<YoutubeTrack>.unmodifiable(accumulated),
        songsNextPageToken: nextToken,
        clearSongsNextPageToken: nextToken == null,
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
