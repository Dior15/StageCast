import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/data/youtube/stream_extractor.dart';
import 'package:stagecast/features/queue/queue_controller.dart';
import 'package:stagecast/features/stage/home_feed_controller.dart';

class _FakeHomeFeedExtractor implements StreamExtractorRepository {
  int karaokeCalls = 0;
  int songsCalls = 0;
  Object? karaokeError;
  Object? songsError;
  List<YoutubeTrack> karaokeResults = const <YoutubeTrack>[];
  List<YoutubeTrack> songsResults = const <YoutubeTrack>[];

  @override
  Future<List<YoutubeTrack>> search(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
  }) async {
    if (query == kHomeKaraokeQuery) {
      karaokeCalls++;
      if (karaokeError != null) throw karaokeError!;
      return karaokeResults;
    }
    if (query == kHomeSongsQuery) {
      songsCalls++;
      if (songsError != null) throw songsError!;
      return songsResults;
    }
    return const <YoutubeTrack>[];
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
}
