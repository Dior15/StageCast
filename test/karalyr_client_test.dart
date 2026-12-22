import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stagecast/data/lyrics/lrclib_client.dart';

class _StubLyricsRepo implements LyricsRepository {
  _StubLyricsRepo(this._handler);

  final Future<SyncedLyrics?> Function() _handler;
  int calls = 0;

  @override
  Future<SyncedLyrics?> fetchSyncedLyrics({
    required String videoId,
    required String title,
    String channelName = '',
    int durationSec = 0,
  }) {
    calls++;
    return _handler();
  }
}

void main() {
  const SyncedLyrics wordSyncedLyrics = SyncedLyrics(
    trackName: 'Song',
    artistName: 'Artist',
    lines: <LyricLine>[
      LyricLine(
        timestampMs: 1000,
        endTimestampMs: 2500,
        text: 'Hello world',
        words: <LyricWord>[
          LyricWord(text: 'Hello ', startMs: 1000, endMs: 1700),
          LyricWord(text: 'world', startMs: 1700, endMs: 2500),
        ],
      ),
    ],
  );

  const SyncedLyrics lineSyncedLyrics = SyncedLyrics(
    trackName: 'Song',
    artistName: 'Artist',
    lines: <LyricLine>[
      LyricLine(timestampMs: 1000, text: 'Hello world'),
    ],
  );

  group('KaralyrClient', () {
    test('fetches Enhanced LRC from /api/get and caches by videoId', () async {
      int requests = 0;
      final MockClient mock = MockClient((http.Request req) async {
        requests++;
        expect(req.url.host, equals('karalyr.com'));
        expect(req.url.path, equals('/api/get'));
        return http.Response(
          jsonEncode(<String, Object?>{
            'trackName': 'Refactor My Heart',
            'artistName': 'Neon Practice',
            'syncedLyrics':
                '[00:02.00]<00:02.00>Me<00:02.30>mo<00:02.60>ries <00:03.00>stay<00:03.50>',
            'karalyr': <String, Object?>{'has_word_timing': true},
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });

      final KaralyrClient client = KaralyrClient(client: mock);
      final SyncedLyrics? first = await client.fetchSyncedLyrics(
        videoId: 'yt-k1',
        title: 'Neon Practice - Refactor My Heart',
        durationSec: 212,
      );
      final SyncedLyrics? second = await client.fetchSyncedLyrics(
        videoId: 'yt-k1',
        title: 'Neon Practice - Refactor My Heart',
        durationSec: 212,
      );

      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(requests, equals(1));
      expect(first!.granularity, equals(LyricsTimingGranularity.wordSynced));
      expect(first.lines.first.text, equals('Memories stay'));
      expect(first.lines.first.words.length, equals(4));
      expect(first.lines.first.words.last.endMs, equals(3500));
    });

    test('falls back to /api/search and prefers word-timed entry within 2s',
        () async {
      final List<String> paths = <String>[];
      final MockClient mock = MockClient((http.Request req) async {
        paths.add(req.url.path);
        if (req.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        return http.Response(
          jsonEncode(<Map<String, Object?>>[
            <String, Object?>{
              'trackName': 'Track',
              'artistName': 'Artist',
              'duration': 200,
              'syncedLyrics': '[00:01.00]Line only version',
              'karalyr': <String, Object?>{'has_word_timing': false},
            },
            <String, Object?>{
              'trackName': 'Track',
              'artistName': 'Artist',
              'duration': 201.5,
              'syncedLyrics': '[00:01.00]<00:01.00>Word <00:01.50>version<00:02.00>',
              'karalyr': <String, Object?>{'has_word_timing': true},
            },
          ]),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });

      final KaralyrClient client = KaralyrClient(client: mock);
      final SyncedLyrics? result = await client.fetchSyncedLyrics(
        videoId: 'yt-k2',
        title: 'Artist - Track',
        durationSec: 200,
      );

      expect(paths, equals(<String>['/api/get', '/api/search']));
      expect(result, isNotNull);
      expect(result!.granularity, equals(LyricsTimingGranularity.wordSynced));
      expect(result.lines.first.text, equals('Word version'));
    });

    test('caches 404 misses and returns null on timeout/error', () async {
      int requests = 0;
      final MockClient missMock = MockClient((http.Request req) async {
        requests++;
        return http.Response(
          req.url.path == '/api/get' ? 'Not found' : '[]',
          req.url.path == '/api/get' ? 404 : 200,
        );
      });

      final KaralyrClient missClient = KaralyrClient(client: missMock);
      expect(
        await missClient.fetchSyncedLyrics(
          videoId: 'yt-miss',
          title: 'Artist - Missing',
        ),
        isNull,
      );
      expect(
        await missClient.fetchSyncedLyrics(
          videoId: 'yt-miss',
          title: 'Artist - Missing',
        ),
        isNull,
      );
      expect(requests, equals(2));

      final MockClient slowMock = MockClient((http.Request req) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return http.Response('{}', 200);
      });
      final KaralyrClient slowClient = KaralyrClient(
        client: slowMock,
        timeout: const Duration(milliseconds: 30),
      );
      expect(
        await slowClient.fetchSyncedLyrics(
          videoId: 'yt-slow',
          title: 'Artist - Slow',
        ),
        isNull,
      );
    });
  });

  group('CompositeLyricsRepository', () {
    test('prefers word-synced primary over line-synced fallback', () async {
      final _StubLyricsRepo primary =
          _StubLyricsRepo(() async => wordSyncedLyrics);
      final _StubLyricsRepo fallback =
          _StubLyricsRepo(() async => lineSyncedLyrics);
      final CompositeLyricsRepository composite = CompositeLyricsRepository(
        primaryWordSync: primary,
        fallback: fallback,
      );

      final SyncedLyrics? result = await composite.fetchSyncedLyrics(
        videoId: 'v1',
        title: 'Artist - Song',
      );
      expect(result, same(wordSyncedLyrics));
      expect(primary.calls, equals(1));
      expect(fallback.calls, equals(1));
    });

    test('falls back to LRCLIB line-synced when primary returns null or throws',
        () async {
      final _StubLyricsRepo primary = _StubLyricsRepo(() async {
        throw StateError('network down');
      });
      final _StubLyricsRepo fallback =
          _StubLyricsRepo(() async => lineSyncedLyrics);
      final CompositeLyricsRepository composite = CompositeLyricsRepository(
        primaryWordSync: primary,
        fallback: fallback,
      );

      final SyncedLyrics? result = await composite.fetchSyncedLyrics(
        videoId: 'v2',
        title: 'Artist - Song',
      );
      expect(result, same(lineSyncedLyrics));
    });

    test('prefers word-synced fallback over line-synced primary', () async {
      final _StubLyricsRepo primary =
          _StubLyricsRepo(() async => lineSyncedLyrics);
      final _StubLyricsRepo fallback =
          _StubLyricsRepo(() async => wordSyncedLyrics);
      final CompositeLyricsRepository composite = CompositeLyricsRepository(
        primaryWordSync: primary,
        fallback: fallback,
      );

      final SyncedLyrics? result = await composite.fetchSyncedLyrics(
        videoId: 'v3',
        title: 'Artist - Song',
      );
      expect(result, same(wordSyncedLyrics));
    });

    test('returns null when both sources miss and caches the result', () async {
      final _StubLyricsRepo primary = _StubLyricsRepo(() async => null);
      final _StubLyricsRepo fallback = _StubLyricsRepo(() async => null);
      final CompositeLyricsRepository composite = CompositeLyricsRepository(
        primaryWordSync: primary,
        fallback: fallback,
      );

      expect(
        await composite.fetchSyncedLyrics(videoId: 'v4', title: 'Missing'),
        isNull,
      );
      expect(
        await composite.fetchSyncedLyrics(videoId: 'v4', title: 'Missing'),
        isNull,
      );
      expect(primary.calls, equals(1));
      expect(fallback.calls, equals(1));
    });
  });
}
