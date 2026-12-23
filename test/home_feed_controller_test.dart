import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/data/youtube/stream_extractor.dart';
import 'package:stagecast/features/queue/queue_controller.dart';
import 'package:stagecast/features/stage/home_feed_controller.dart';

class _FakeHomeFeedExtractor implements StreamExtractorRepository {
  int karaokeCalls = 0;
  int songsCalls = 0;
  final List<String?> karaokeTokens = <String?>[];
  final List<String?> songsTokens = <String?>[];
  Object? karaokeError;
  Object? songsError;
  List<YoutubeTrack> karaokeResults = const <YoutubeTrack>[];
  List<YoutubeTrack> songsResults = const <YoutubeTrack>[];
  List<YoutubeSearchPage>? karaokePages;
  List<YoutubeSearchPage>? songsPages;
  final Map<int, Object> karaokePageErrors = <int, Object>{};
  final Map<int, Object> songsPageErrors = <int, Object>{};

  @override
  Future<List<YoutubeTrack>> search(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
  }) async {
    final YoutubeSearchPage page = await searchPage(
      query,
      karaokeOnly: karaokeOnly,
      limit: limit,
    );
    return page.tracks;
  }

  @override
  Future<YoutubeSearchPage> searchPage(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
    String? pageToken,
  }) async {
    if (query == kHomeKaraokeQuery) {
      final int callIndex = karaokeCalls++;
      karaokeTokens.add(pageToken);
      if (karaokePageErrors.containsKey(callIndex)) {
        throw karaokePageErrors[callIndex]!;
      }
      if (karaokeError != null) throw karaokeError!;
      if (karaokePages != null) {
        if (callIndex < karaokePages!.length) {
          return karaokePages![callIndex];
        }
        return const YoutubeSearchPage(tracks: <YoutubeTrack>[]);
      }
      return YoutubeSearchPage(tracks: karaokeResults);
    }
    if (query == kHomeSongsQuery) {
      final int callIndex = songsCalls++;
      songsTokens.add(pageToken);
      if (songsPageErrors.containsKey(callIndex)) {
        throw songsPageErrors[callIndex]!;
      }
      if (songsError != null) throw songsError!;
      if (songsPages != null) {
        if (callIndex < songsPages!.length) {
          return songsPages![callIndex];
        }
        return const YoutubeSearchPage(tracks: <YoutubeTrack>[]);
      }
      return YoutubeSearchPage(tracks: songsResults);
    }
    return const YoutubeSearchPage(tracks: <YoutubeTrack>[]);
  }

  @override
  Future<ResolvedStream> resolveStreams(String videoId) {
    throw UnimplementedError();
  }
}

YoutubeTrack _track(String id, String title, {int durationSec = 210}) =>
    YoutubeTrack(
      videoId: id,
      title: title,
      channelName: 'Channel $id',
      durationSec: durationSec,
      thumbnailUrl: 'https://img.youtube.com/vi/$id/mqdefault.jpg',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('kHomeSongsQuery requests official audio for studio-master lyrics sync', () {
    expect(kHomeSongsQuery, equals('popular songs official audio'));
  });

  test('filterHomeShelfTracks deduplicates, filters duration & karaoke titles, and falls back',
      () {
    final List<YoutubeTrack> raw = <YoutubeTrack>[
      _track('1', 'Song One', durationSec: 200),
      _track('1', 'Song One Duplicate', durationSec: 200),
      _track('2', 'Too Short', durationSec: 45),
      _track('3', '1 Hour Chill Mix', durationSec: 3600),
      _track('4', 'Song Two Karaoke Version', durationSec: 210),
      _track('5', 'Song Three', durationSec: 240),
      _track('6', 'Song Four', durationSec: 185),
      _track('7', 'Song Five', durationSec: 260),
      _track('8', 'Song Six (Slowed + Reverb)', durationSec: 230),
      _track('9', 'Song Seven (Sped Up)', durationSec: 170),
      _track('10', 'Song Eight 8D Audio', durationSec: 205),
      _track('11', 'Song Nine Nightcore', durationSec: 165),
    ];

    final List<YoutubeTrack> songs = filterHomeShelfTracks(
      raw,
      excludeKaraokeTitles: true,
    );
    expect(
      songs.map((YoutubeTrack t) => t.videoId).toList(),
      equals(<String>['1', '5', '6', '7']),
    );

    final List<YoutubeTrack> karaoke = filterHomeShelfTracks(
      raw,
      excludeKaraokeTitles: false,
    );
    expect(
      karaoke.map((YoutubeTrack t) => t.videoId).toList(),
      equals(<String>['1', '4', '5', '6', '7', '8', '9', '10', '11']),
    );

    // Small fixture fallback preserves available tracks instead of returning empty.
    final List<YoutubeTrack> small = filterHomeShelfTracks(
      <YoutubeTrack>[
        _track('s1', 'Short Clip Karaoke', durationSec: 60),
        _track('s2', 'Another Song', durationSec: 200),
      ],
      excludeKaraokeTitles: true,
    );
    expect(
      small.map((YoutubeTrack t) => t.videoId).toList(),
      equals(<String>['s1', 's2']),
    );
  });

  test('HomeFeedController caches per session, refreshes on demand, and isolates errors',
      () async {
    final _FakeHomeFeedExtractor extractor = _FakeHomeFeedExtractor()
      ..karaokeResults = <YoutubeTrack>[
        _track('k1', 'Bohemian Rhapsody (Karaoke)'),
      ]
      ..songsError = const StreamExtractionException('Songs unavailable');

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(extractor),
      ],
    );
    addTearDown(container.dispose);

    final HomeFeedController ctrl = container.read(homeFeedProvider.notifier);

    await ctrl.loadIfNeeded();
    HomeFeedState state = container.read(homeFeedProvider);
    expect(extractor.karaokeCalls, equals(1));
    expect(extractor.songsCalls, equals(1));
    expect(state.karaokeTracks, hasLength(1));
    expect(state.karaokeError, isNull);
    expect(state.songTracks, isEmpty);
    expect(state.songsError, equals('Songs unavailable'));

    // Subsequent loadIfNeeded is a no-op (session cache).
    await ctrl.loadIfNeeded();
    expect(extractor.karaokeCalls, equals(1));
    expect(extractor.songsCalls, equals(1));

    // Retrying songs only re-fetches Songs.
    extractor.songsError = null;
    extractor.songsResults = <YoutubeTrack>[
      _track('s1', 'Blinding Lights'),
    ];
    await ctrl.retrySongs();
    state = container.read(homeFeedProvider);
    expect(extractor.karaokeCalls, equals(1));
    expect(extractor.songsCalls, equals(2));
    expect(state.songTracks, hasLength(1));
    expect(state.songsError, isNull);

    // Explicit refresh reloads both shelves.
    await ctrl.refresh();
    expect(extractor.karaokeCalls, equals(2));
    expect(extractor.songsCalls, equals(3));
  });

  test('filterHomeShelfTracks strictly excludes excludeVideoIds even below fallback threshold',
      () {
    final List<YoutubeTrack> filtered = filterHomeShelfTracks(
      <YoutubeTrack>[
        _track('r1', 'Recent One', durationSec: 200),
        _track('r2', 'Recent Two', durationSec: 200),
        _track('keep', 'Keep Me', durationSec: 60),
      ],
      excludeKaraokeTitles: true,
      excludeVideoIds: const <String>{'r1', 'r2'},
    );
    expect(
      filtered.map((YoutubeTrack t) => t.videoId).toList(),
      equals(<String>['keep']),
    );

    final List<YoutubeTrack> allExcluded = filterHomeShelfTracks(
      <YoutubeTrack>[_track('r1', 'Only Recent', durationSec: 200)],
      excludeKaraokeTitles: false,
      excludeVideoIds: const <String>{'r1'},
    );
    expect(allExcluded, isEmpty);
  });

  test('loadMoreKaraoke uses buffered tracks, deduplicates across pages, retries errors, respects 60 cap, and resets on refresh',
      () async {
    List<YoutubeTrack> makeTracks(String prefix, int start, int count) =>
        List<YoutubeTrack>.generate(
          count,
          (int i) => _track('$prefix-${start + i}', '$prefix Song ${start + i}'),
        );

    final _FakeHomeFeedExtractor extractor = _FakeHomeFeedExtractor()
      ..karaokePages = <YoutubeSearchPage>[
        // Page 1 returns 20 tracks -> 12 visible, 8 buffered surplus.
        YoutubeSearchPage(
          tracks: makeTracks('k', 1, 20),
          nextPageToken: 'tok-2',
        ),
        // Page 2 fails once via karaokePageErrors[1] (handled below).
        const YoutubeSearchPage(tracks: <YoutubeTrack>[]),
        // Retry call index 2 returns duplicates + new tracks up to more pages.
        YoutubeSearchPage(
          tracks: <YoutubeTrack>[
            ...makeTracks('k', 19, 4), // k-19, k-20 duplicates + k-21, k-22
            ...makeTracks('k', 23, 18), // k-23..k-40
          ],
          nextPageToken: 'tok-3',
        ),
        YoutubeSearchPage(
          tracks: makeTracks('k', 41, 25), // k-41..k-65 (capped at 60)
          nextPageToken: 'tok-4',
        ),
        // After refresh: returns fresh page 1.
        YoutubeSearchPage(
          tracks: makeTracks('fresh', 1, 5),
        ),
      ]
      ..songsPages = <YoutubeSearchPage>[
        YoutubeSearchPage(
          tracks: makeTracks('s', 1, 14),
        ),
      ];
    // Fail first attempt at page 2 (call index 1).
    extractor.karaokePageErrors[1] =
        const StreamExtractionException('Page 2 failed');

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(extractor),
      ],
    );
    addTearDown(container.dispose);
    final HomeFeedController ctrl = container.read(homeFeedProvider.notifier);

    await ctrl.loadIfNeeded();
    HomeFeedState state = container.read(homeFeedProvider);
    expect(state.visibleKaraokeTracks(const <String>{}), hasLength(12));
    expect(state.karaokeTracks, hasLength(20));
    expect(state.canLoadMoreKaraoke(const <String>{}), isTrue);

    // First Load More fails on page 2, preserves existing tracks & token.
    await ctrl.loadMoreKaraoke();
    state = container.read(homeFeedProvider);
    expect(state.karaokeLoadMoreError, equals('Page 2 failed'));
    expect(state.karaokeTracks, hasLength(20));
    expect(state.karaokeNextPageToken, equals('tok-2'));
    expect(state.visibleKaraokeTracks(const <String>{}), hasLength(12));

    // Retry Load More succeeds, dedupes k-19/k-20, raises visible limit to 24.
    await ctrl.loadMoreKaraoke();
    state = container.read(homeFeedProvider);
    expect(state.karaokeLoadMoreError, isNull);
    expect(state.karaokeTracks, hasLength(40));
    expect(state.karaokeVisibleLimit, equals(24));
    expect(state.visibleKaraokeTracks(const <String>{}), hasLength(24));
    expect(
      state.karaokeTracks.map((YoutubeTrack t) => t.videoId).toSet(),
      hasLength(40),
    );

    // Next Load More uses already-buffered items (24..36) without network call!
    final int callsBeforeBuffered = extractor.karaokeCalls;
    await ctrl.loadMoreKaraoke();
    state = container.read(homeFeedProvider);
    expect(extractor.karaokeCalls, equals(callsBeforeBuffered));
    expect(state.karaokeVisibleLimit, equals(36));
    expect(state.visibleKaraokeTracks(const <String>{}), hasLength(36));

    // Next two Load More clicks hit page 3 and cap at kHomeMaxShelfItems (60).
    await ctrl.loadMoreKaraoke();
    state = container.read(homeFeedProvider);
    expect(state.karaokeTracks, hasLength(60));
    expect(state.karaokeVisibleLimit, equals(48));

    await ctrl.loadMoreKaraoke();
    state = container.read(homeFeedProvider);
    expect(state.karaokeVisibleLimit, equals(60));
    expect(state.visibleKaraokeTracks(const <String>{}), hasLength(60));
    expect(state.canLoadMoreKaraoke(const <String>{}), isFalse);

    // Refresh resets pagination back to page 1.
    await ctrl.refresh();
    state = container.read(homeFeedProvider);
    expect(state.karaokeVisibleLimit, equals(kHomeRailLimit));
    expect(state.karaokeLoadMoreError, isNull);
    expect(state.karaokeNextPageToken, isNull);
    expect(
      state.visibleKaraokeTracks(const <String>{}).map((YoutubeTrack t) => t.videoId),
      equals(<String>['fresh-1', 'fresh-2', 'fresh-3', 'fresh-4', 'fresh-5']),
    );
  });

  test('visible tracks exclude recentVideoIds and Songs Load More appends without error',
      () async {
    final _FakeHomeFeedExtractor extractor = _FakeHomeFeedExtractor()
      ..karaokePages = <YoutubeSearchPage>[
        YoutubeSearchPage(tracks: <YoutubeTrack>[_track('k1', 'Karaoke 1')]),
      ]
      ..songsPages = <YoutubeSearchPage>[
        YoutubeSearchPage(
          tracks: List<YoutubeTrack>.generate(
            12,
            (int i) => _track('s${i + 1}', 'Song ${i + 1}'),
          ),
          nextPageToken: 'songs-tok-2',
        ),
        YoutubeSearchPage(
          tracks: <YoutubeTrack>[_track('s13', 'Song 13')],
        ),
      ];

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(extractor),
      ],
    );
    addTearDown(container.dispose);
    final HomeFeedController ctrl = container.read(homeFeedProvider.notifier);

    await ctrl.loadIfNeeded();
    HomeFeedState state = container.read(homeFeedProvider);
    expect(
      state.visibleSongTracks(const <String>{'s1', 's2'}).map((YoutubeTrack t) => t.videoId),
      isNot(anyElement(isIn(<String>['s1', 's2']))),
    );
    expect(state.canLoadMoreSongs(const <String>{'s1', 's2'}), isTrue);

    await ctrl.loadMoreSongs();
    state = container.read(homeFeedProvider);
    expect(state.songTracks.map((YoutubeTrack t) => t.videoId), contains('s13'));
    expect(state.canLoadMoreSongs(const <String>{}), isFalse);
  });
}
