import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stagecast/data/lyrics/lrclib_client.dart';

void main() {
  group('parseLrc', () {
    test('parses timestamps, multi-timestamps, offset, metadata, and sorting',
        () {
      const String raw = '''
[ti:Test Song]
[ar:Test Artist]
[offset:500]
[00:10.00]Second chronological line
[00:05.50][00:20.250]Repeated chorus
[00:12.5]Half second line
[00:15]No fraction line
[00:18:20]Colon fraction line
[00:14.00]
''';

      final List<LyricLine> lines = parseLrc(raw);
      expect(lines.length, equals(7));

      expect(lines[0].timestampMs, equals(6000));
      expect(lines[0].text, equals('Repeated chorus'));

      expect(lines[1].timestampMs, equals(10500));
      expect(lines[1].text, equals('Second chronological line'));

      expect(lines[2].timestampMs, equals(13000));
      expect(lines[2].text, equals('Half second line'));

      expect(lines[3].timestampMs, equals(14500));
      expect(lines[3].text, isEmpty);

      expect(lines[4].timestampMs, equals(15500));
      expect(lines[4].text, equals('No fraction line'));

      expect(lines[5].timestampMs, equals(18700));
      expect(lines[5].text, equals('Colon fraction line'));

      expect(lines[6].timestampMs, equals(20750));
      expect(lines[6].text, equals('Repeated chorus'));

      final SyncedLyrics lyrics = SyncedLyrics(
        trackName: 'Test Song',
        artistName: 'Test Artist',
        lines: lines,
      );

      expect(lyrics.activeIndexAt(5999), equals(-1));
      expect(lyrics.activeLineAt(5999), isNull);
      expect(lyrics.nextLineAt(5999), equals('Repeated chorus'));

      expect(lyrics.activeIndexAt(6000), equals(0));
      expect(lyrics.activeLineAt(6000), equals('Repeated chorus'));
      expect(lyrics.nextLineAt(6000), equals('Second chronological line'));

      // Empty break line returns null active and skips ahead for nextLineAt.
      expect(lyrics.activeLineAt(14500), isNull);
      expect(lyrics.nextLineAt(14500), equals('No fraction line'));

      expect(lyrics.activeLineAt(25000), equals('Repeated chorus'));
      expect(lyrics.nextLineAt(25000), isNull);
    });
  });

  group('parseTrackQuery', () {
    test('strips YouTube suffixes and splits Artist - Track', () {
      final parsed = parseTrackQuery(
        'Journey - Don\'t Stop Believin\' (Official Video) [HD]',
        'Journey - Topic',
      );
      expect(parsed.artistName, equals('Journey'));
      expect(parsed.trackName, equals("Don't Stop Believin'"));
    });

    test('falls back to cleaned channel name when title has no separator', () {
      final parsed = parseTrackQuery(
        'Mr. Brightside (Karaoke Version)',
        'The KillersVEVO',
      );
      expect(parsed.trackName, equals('Mr. Brightside'));
      expect(parsed.artistName, equals('The Killers'));
    });
  });

  group('LrcLibClient', () {
    test('short-circuits in 1 request when /api/get returns word-synced lyrics',
        () async {
      const String wordYaml = '''
version: "1.0"
lines:
  - text: Is this the real life?
    start_ms: 1000
    words:
      - text: "Is "
        start_ms: 1000
      - text: "this "
        start_ms: 1300
      - text: "the "
        start_ms: 1500
      - text: "real "
        start_ms: 1700
      - text: "life?"
        start_ms: 2100
        end_ms: 2700
''';
      int requestCount = 0;
      final MockClient mock = MockClient((http.Request req) async {
        requestCount++;
        expect(req.url.path, equals('/api/get'));
        expect(req.url.queryParameters['artist_name'], equals('Queen'));
        expect(req.url.queryParameters['track_name'], equals('Bohemian Rhapsody'));
        return http.Response(
          jsonEncode(<String, Object?>{
            'trackName': 'Bohemian Rhapsody',
            'artistName': 'Queen',
            'hasWordSync': true,
            'lyricsfile': wordYaml,
            'syncedLyrics': '[00:01.00]Is this the real life?',
          }),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? first = await client.fetchSyncedLyrics(
        videoId: 'yt-q1-word',
        title: 'Queen - Bohemian Rhapsody (Official Video)',
        durationSec: 354,
      );
      final SyncedLyrics? second = await client.fetchSyncedLyrics(
        videoId: 'yt-q1-word',
        title: 'Queen - Bohemian Rhapsody (Official Video)',
        durationSec: 354,
      );

      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(first!.granularity, equals(LyricsTimingGranularity.wordSynced));
      expect(requestCount, equals(1));
    });

    test('checks /api/v2/search after line-synced /api/get and skips hydration if no word sync',
        () async {
      final List<String> paths = <String>[];
      final MockClient mock = MockClient((http.Request req) async {
        paths.add(req.url.path);
        if (req.url.path == '/api/get') {
          expect(req.url.queryParameters['artist_name'], equals('Queen'));
          expect(req.url.queryParameters['track_name'], equals('Bohemian Rhapsody'));
          return http.Response(
            jsonEncode(<String, Object?>{
              'trackName': 'Bohemian Rhapsody',
              'artistName': 'Queen',
              'syncedLyrics':
                  '[00:01.00]Is this the real life?\n[00:04.00]Is this just fantasy?',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode(<Map<String, Object?>>[
            <String, Object?>{
              'id': 3204719,
              'trackName': 'Bohemian Rhapsody',
              'artistName': 'Queen',
              'duration': 355.0,
              'instrumental': false,
              'hasWordSync': false,
              'hasPlainLyrics': true,
              'hasSyncedLyrics': true,
              'hasLyricsfile': true,
            },
          ]),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? first = await client.fetchSyncedLyrics(
        videoId: 'yt-q1',
        title: 'Queen - Bohemian Rhapsody (Official Video)',
        durationSec: 354,
      );
      final SyncedLyrics? second = await client.fetchSyncedLyrics(
        videoId: 'yt-q1',
        title: 'Queen - Bohemian Rhapsody (Official Video)',
        durationSec: 354,
      );

      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(paths, equals(<String>['/api/get', '/api/v2/search']));
      expect(first!.activeLineAt(1500), equals('Is this the real life?'));
      expect(first.nextLineAt(1500), equals('Is this just fantasy?'));
    });

    test('falls back to /api/v2/search, picks closest duration match, and hydrates /api/get/{id}',
        () async {
      final List<String> paths = <String>[];
      final MockClient mock = MockClient((http.Request req) async {
        paths.add(req.url.path);
        if (req.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        if (req.url.path == '/api/v2/search') {
          return http.Response(
            jsonEncode(<Map<String, Object?>>[
              <String, Object?>{
                'id': 11,
                'trackName': 'Wrong Edit',
                'artistName': 'The Killers',
                'duration': 120,
                'hasSyncedLyrics': true,
                'hasWordSync': false,
              },
              <String, Object?>{
                'id': 12,
                'trackName': 'No Sync',
                'artistName': 'The Killers',
                'duration': 222,
                'hasSyncedLyrics': false,
                'hasWordSync': false,
              },
              <String, Object?>{
                'id': 13,
                'trackName': 'Mr. Brightside',
                'artistName': 'The Killers',
                'duration': 223,
                'hasSyncedLyrics': true,
                'hasWordSync': false,
              },
            ]),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/get/13') {
          return http.Response(
            jsonEncode(<String, Object?>{
              'id': 13,
              'trackName': 'Mr. Brightside',
              'artistName': 'The Killers',
              'duration': 223,
              'syncedLyrics': '[00:02.00]Coming out of my cage',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
        videoId: 'yt-mb',
        title: 'The Killers - Mr. Brightside (Lyrics)',
        durationSec: 222,
      );

      expect(paths, equals(<String>['/api/get', '/api/v2/search', '/api/get/13']));
      expect(lyrics, isNotNull);
      expect(lyrics!.activeLineAt(2500), equals('Coming out of my cage'));
    });

    test('caches null misses so repeated toggles do not spam LRCLIB', () async {
      int requestCount = 0;
      final MockClient mock = MockClient((http.Request req) async {
        requestCount++;
        return http.Response(
          req.url.path == '/api/get' ? 'Not found' : '[]',
          req.url.path == '/api/get' ? 404 : 200,
        );
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      expect(
        await client.fetchSyncedLyrics(
          videoId: 'yt-miss',
          title: 'Unknown - Song',
        ),
        isNull,
      );
      expect(requestCount, equals(2));

      expect(
        await client.fetchSyncedLyrics(
          videoId: 'yt-miss',
          title: 'Unknown - Song',
        ),
        isNull,
      );
      expect(requestCount, equals(2));
    });

    test('parses lyricsfile YAML word timings and prefers hasWordSync in v2 search',
        () async {
      const String lyricsFile = '''
version: "1.0"
metadata:
  title: Still Alive
lines:
  - text: This was a triumph.
    words:
      - text: "This "
        start_ms: 290
      - text: "was "
        start_ms: 550
      - text: "a "
        start_ms: 700
      - text: "triumph."
        start_ms: 1020
        end_ms: 1650
''';

      final MockClient mock = MockClient((http.Request req) async {
        if (req.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        if (req.url.path == '/api/v2/search') {
          return http.Response(
            jsonEncode(<Map<String, Object?>>[
              <String, Object?>{
                'id': 31,
                'trackName': 'Still Alive',
                'artistName': 'Aperture',
                'duration': 176,
                'hasSyncedLyrics': true,
                'hasWordSync': false,
              },
              <String, Object?>{
                'id': 32,
                'trackName': 'Still Alive',
                'artistName': 'Aperture',
                'duration': 177,
                'hasSyncedLyrics': true,
                'hasWordSync': true,
              },
            ]),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/get/32') {
          return http.Response(
            jsonEncode(<String, Object?>{
              'id': 32,
              'trackName': 'Still Alive',
              'artistName': 'Aperture',
              'duration': 177,
              'hasWordSync': true,
              'lyricsfile': lyricsFile,
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
        videoId: 'yt-sa',
        title: 'Aperture - Still Alive',
        durationSec: 176,
      );

      expect(lyrics, isNotNull);
      expect(lyrics!.granularity, equals(LyricsTimingGranularity.wordSynced));
      expect(lyrics.lines.length, equals(1));
      expect(lyrics.lines.first.timestampMs, equals(290));
      expect(lyrics.lines.first.endTimestampMs, equals(1650));
      expect(lyrics.lines.first.words.length, equals(4));
      expect(
        lyrics.lines.first.words.map((LyricWord w) => w.text).join(),
        equals('This was a triumph.'),
      );
      expect(lyrics.lines.first.words[0].endMs, equals(550));
      expect(lyrics.lines.first.words[3].endMs, equals(1650));
    });

    test('regression: Bruno Mars - Locked Out of Heaven upgrades line-synced /api/get to word-synced /api/v2/search despite 6s MV intro delta',
        () async {
      const String lyricsFile = '''
version: "1.0"
lines:
  - text: "Oh yeah yeah"
    start_ms: 500
    words:
      - text: "Oh "
        start_ms: 500
      - text: "yeah "
        start_ms: 850
      - text: "yeah"
        start_ms: 1200
        end_ms: 1700
''';
      final List<Uri> seenUris = <Uri>[];
      final MockClient mock = MockClient((http.Request req) async {
        seenUris.add(req.url);
        if (req.url.path == '/api/get') {
          return http.Response(
            jsonEncode(<String, Object?>{
              'trackName': 'Locked Out of Heaven',
              'artistName': 'Bruno Mars',
              'duration': 233,
              'syncedLyrics': '[00:00.50]Oh yeah yeah',
              'hasWordSync': false,
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/v2/search') {
          expect(
            req.url.queryParameters['q'],
            equals('Bruno Mars Locked Out of Heaven'),
          );
          return http.Response(
            jsonEncode(<Map<String, Object?>>[
              <String, Object?>{
                'id': 41,
                'trackName': 'Locked Out of Heaven',
                'artistName': 'Bruno Mars',
                'duration': 233,
                'hasSyncedLyrics': true,
                'hasWordSync': false,
              },
              <String, Object?>{
                'id': 42,
                'trackName': 'Locked Out of Heaven',
                'artistName': 'Bruno Mars',
                'duration': 240,
                'hasSyncedLyrics': true,
                'hasWordSync': true,
              },
            ]),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/get/42') {
          return http.Response(
            jsonEncode(<String, Object?>{
              'id': 42,
              'trackName': 'Locked Out of Heaven',
              'artistName': 'Bruno Mars',
              'duration': 240,
              'hasWordSync': true,
              'lyricsfile': lyricsFile,
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
        videoId: 'yt-loh',
        title: 'Bruno Mars - Locked Out of Heaven (Official Music Video)',
        channelName: 'Bruno Mars',
        durationSec: 234,
      );

      expect(
        seenUris.map((Uri u) => u.path),
        equals(<String>['/api/get', '/api/v2/search', '/api/get/42']),
      );
      expect(lyrics, isNotNull);
      expect(lyrics!.granularity, equals(LyricsTimingGranularity.wordSynced));
      expect(lyrics.lines.first.text, equals('Oh yeah yeah'));
      expect(lyrics.lines.first.words.length, equals(3));
    });

    test('regression: Taylor Swift - Daylight includes artist in /api/v2/search and rejects closer wrong-artist word-synced hits',
        () async {
      const String taylorYaml = '''
version: "1.0"
lines:
  - text: "My love was as cruel as the cities I lived in"
    start_ms: 1000
    words:
      - text: "My "
        start_ms: 1000
      - text: "love"
        start_ms: 1300
        end_ms: 1800
''';
      final MockClient mock = MockClient((http.Request req) async {
        if (req.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        if (req.url.path == '/api/v2/search') {
          expect(req.url.queryParameters['q'], equals('Taylor Swift Daylight'));
          return http.Response(
            jsonEncode(<Map<String, Object?>>[
              <String, Object?>{
                'id': 51,
                'trackName': 'Daylight',
                'artistName': 'David Kushner',
                'duration': 293,
                'hasSyncedLyrics': true,
                'hasWordSync': true,
              },
              <String, Object?>{
                'id': 52,
                'trackName': 'Daylight',
                'artistName': 'Maroon 5',
                'duration': 293,
                'hasSyncedLyrics': true,
                'hasWordSync': true,
              },
              <String, Object?>{
                'id': 53,
                'trackName': 'Daylight',
                'artistName': 'Taylor Swift',
                'duration': 298,
                'hasSyncedLyrics': true,
                'hasWordSync': true,
              },
            ]),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/get/53') {
          return http.Response(
            jsonEncode(<String, Object?>{
              'id': 53,
              'trackName': 'Daylight',
              'artistName': 'Taylor Swift',
              'duration': 298,
              'hasWordSync': true,
              'lyricsfile': taylorYaml,
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
        videoId: 'yt-daylight',
        title: 'Taylor Swift - Daylight (Official Audio)',
        channelName: 'TaylorSwiftVEVO',
        durationSec: 293,
      );

      expect(lyrics, isNotNull);
      expect(lyrics!.artistName, equals('Taylor Swift'));
      expect(lyrics.granularity, equals(LyricsTimingGranularity.wordSynced));
    });

    test('regression: Tate McRae - Just Keep Watching (From F1® The Movie) hydrates word-synced /api/get/{id} from v2 search',
        () async {
      const String jkwYaml = '''
version: "1.0"
lines:
  - text: "Just keep watching"
    start_ms: 800
    words:
      - text: "Just "
        start_ms: 800
      - text: "keep "
        start_ms: 1100
      - text: "watching"
        start_ms: 1400
        end_ms: 2100
''';
      final List<String> paths = <String>[];
      final MockClient mock = MockClient((http.Request req) async {
        paths.add(req.url.path);
        if (req.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        if (req.url.path == '/api/v2/search') {
          expect(
            req.url.queryParameters['q'],
            equals('Tate McRae Just Keep Watching'),
          );
          return http.Response(
            jsonEncode(<Map<String, Object?>>[
              <String, Object?>{
                'id': 101,
                'trackName': 'Just Keep Watching',
                'artistName': 'Tate McRae',
                'duration': 162,
                'hasSyncedLyrics': true,
                'hasWordSync': false,
              },
              <String, Object?>{
                'id': 202,
                'trackName': 'Just Keep Watching (From F1® The Movie)',
                'artistName': 'Tate McRae',
                'duration': 164,
                'hasSyncedLyrics': true,
                'hasWordSync': true,
              },
            ]),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/get/202') {
          return http.Response(
            jsonEncode(<String, Object?>{
              'id': 202,
              'trackName': 'Just Keep Watching (From F1® The Movie)',
              'artistName': 'Tate McRae',
              'duration': 164,
              'hasWordSync': true,
              'lyricsfile': jkwYaml,
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
        videoId: 'yt-jkw',
        title: 'Tate McRae - Just Keep Watching (From F1® The Movie) (Official Video)',
        channelName: 'Tate McRae',
        durationSec: 162,
      );

      expect(paths, equals(<String>['/api/get', '/api/v2/search', '/api/get/202']));
      expect(lyrics, isNotNull);
      expect(lyrics!.granularity, equals(LyricsTimingGranularity.wordSynced));
      expect(lyrics.lines.first.words.length, equals(3));
    });

    test('parses flush-indented serde_yaml lyricsfile word timings', () {
      const String flushYaml = '''
version: "1.0"
lines:
- text: "Flush line"
  start_ms: 1000.0
  words:
  - text: "Flush "
    start_ms: 1000
  - text: "line"
    start_ms: 1400
    end_ms: 1900.4
''';
      final List<LyricLine> lines = parseLyricsFile(flushYaml);
      expect(lines.length, equals(1));
      expect(lines.first.timestampMs, equals(1000));
      expect(lines.first.hasWordTimings, isTrue);
      expect(lines.first.words.length, equals(2));
      expect(lines.first.words.last.endMs, equals(1900));
    });

    test('does not treat literal <3 in syncedLyrics as word-synced', () async {
      final MockClient mock = MockClient((http.Request req) async {
        if (req.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        if (req.url.path == '/api/v2/search') {
          return http.Response(
            jsonEncode(<Map<String, Object?>>[
              <String, Object?>{
                'id': 61,
                'trackName': 'Love Song',
                'artistName': 'Artist',
                'duration': 200,
                'hasSyncedLyrics': true,
                'hasWordSync': false,
              },
              <String, Object?>{
                'id': 62,
                'trackName': 'Love Song',
                'artistName': 'Artist',
                'duration': 200,
                'hasSyncedLyrics': true,
                'hasWordSync': true,
              },
            ]),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/get/62') {
          return http.Response(
            jsonEncode(<String, Object?>{
              'id': 62,
              'trackName': 'Love Song',
              'artistName': 'Artist',
              'duration': 200,
              'hasWordSync': true,
              'lyricsfile': '''
version: "1.0"
lines:
  - text: "I love you"
    start_ms: 1000
    words:
      - text: "I "
        start_ms: 1000
      - text: "love "
        start_ms: 1200
      - text: "you"
        start_ms: 1500
        end_ms: 1900
''',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
        videoId: 'yt-heart',
        title: 'Artist - Love Song',
        durationSec: 200,
      );

      expect(lyrics, isNotNull);
      expect(lyrics!.granularity, equals(LyricsTimingGranularity.wordSynced));
      expect(lyrics.lines.first.text, equals('I love you'));
    });

    test('hydrates Enhanced LRC inline word-synced record and falls back if #1 hydration 404s',
        () async {
      final List<String> paths = <String>[];
      final MockClient mock = MockClient((http.Request req) async {
        paths.add(req.url.path);
        if (req.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        if (req.url.path == '/api/v2/search') {
          return http.Response(
            jsonEncode(<Map<String, Object?>>[
              <String, Object?>{
                'id': 71,
                'trackName': 'Track',
                'artistName': 'Artist',
                'duration': 200,
                'hasSyncedLyrics': true,
                'hasWordSync': true,
              },
              <String, Object?>{
                'id': 72,
                'trackName': 'Track',
                'artistName': 'Artist',
                'duration': 201,
                'hasSyncedLyrics': true,
                'hasWordSync': true,
              },
            ]),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/get/71') {
          return http.Response('Not found', 404);
        }
        if (req.url.path == '/api/get/72') {
          return http.Response(
            jsonEncode(<String, Object?>{
              'id': 72,
              'trackName': 'Track',
              'artistName': 'Artist',
              'duration': 201,
              'syncedLyrics':
                  '[00:01.00]<00:01.00>Word <00:01.50>version<00:02.00>',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
        videoId: 'yt-elrc-fallback',
        title: 'Artist - Track',
        durationSec: 200,
      );

      expect(
        paths,
        equals(<String>['/api/get', '/api/v2/search', '/api/get/71', '/api/get/72']),
      );
      expect(lyrics, isNotNull);
      expect(lyrics!.granularity, equals(LyricsTimingGranularity.wordSynced));
      expect(lyrics.lines.first.text, equals('Word version'));
    });

    test('recovers on fan-upload channel via fallback title-only v2 search query',
        () async {
      final List<String?> queries = <String?>[];
      final MockClient mock = MockClient((http.Request req) async {
        if (req.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        if (req.url.path == '/api/v2/search') {
          final String? q = req.url.queryParameters['q'];
          queries.add(q);
          if (q == 'RandomUser123 Bohemian Rhapsody') {
            return http.Response('[]', 200);
          }
          return http.Response(
            jsonEncode(<Map<String, Object?>>[
              <String, Object?>{
                'id': 81,
                'trackName': 'Bohemian Rhapsody',
                'artistName': 'Queen',
                'duration': 354,
                'hasSyncedLyrics': true,
                'hasWordSync': false,
              },
            ]),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        if (req.url.path == '/api/get/81') {
          return http.Response(
            jsonEncode(<String, Object?>{
              'id': 81,
              'trackName': 'Bohemian Rhapsody',
              'artistName': 'Queen',
              'duration': 354,
              'syncedLyrics': '[00:01.00]Is this the real life?',
            }),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
        videoId: 'yt-fan',
        title: 'Bohemian Rhapsody (Lyrics)',
        channelName: 'RandomUser123',
        durationSec: 354,
      );

      expect(
        queries,
        equals(<String?>['RandomUser123 Bohemian Rhapsody', 'Bohemian Rhapsody']),
      );
      expect(lyrics, isNotNull);
      expect(lyrics!.artistName, equals('Queen'));
    });

    test('lyricsRepositoryProvider resolves directly to LrcLibClient', () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);

      expect(container.read(lyricsRepositoryProvider), isA<LrcLibClient>());
    });

    test('parseLyricsFile handles whitespace-only word entries without throwing',
        () {
      const String whitespaceWordsYaml = '''
version: "1.0"
lines:
  - text: "Instrumental line"
    start_ms: 1000
    end_ms: 2500
    words:
      - text: "   "
        start_ms: 1000
      - text: " "
        start_ms: 1500
  - text: "Valid line"
    start_ms: 3000
    words:
      - text: "Valid "
        start_ms: 3000
      - text: "line"
        start_ms: 3400
        end_ms: 3900
''';
      final List<LyricLine> lines = parseLyricsFile(whitespaceWordsYaml);
      expect(lines.length, equals(2));
      expect(lines[0].text, equals('Instrumental line'));
      expect(lines[0].words, isEmpty);
      expect(lines[0].timestampMs, equals(1000));
      expect(lines[1].hasWordTimings, isTrue);
      expect(lines[1].words.length, equals(2));
    });

    test('decodes UTF-8 JSON bodies even when Content-Type omits charset=utf-8',
        () async {
      final MockClient mock = MockClient((http.Request req) async {
        final String payload = jsonEncode(<String, Object?>{
          'trackName': 'Café F1®',
          'artistName': 'YOASOBI',
          'hasWordSync': true,
          'lyricsfile': '''
version: "1.0"
lines:
  - text: "It’s アイドル"
    start_ms: 1000
    words:
      - text: "It’s "
        start_ms: 1000
      - text: "アイドル"
        start_ms: 1400
        end_ms: 2000
''',
        });
        return http.Response.bytes(
          utf8.encode(payload),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
        videoId: 'yt-utf8',
        title: 'YOASOBI - Café F1®',
        durationSec: 200,
      );

      expect(lyrics, isNotNull);
      expect(lyrics!.trackName, equals('Café F1®'));
      expect(lyrics.lines.first.text, equals('It’s アイドル'));
      expect(lyrics.lines.first.words.last.text, equals('アイドル'));
    });

    test('live metadata: u9raS7-NisU and 8ORKG0i07Dc return word-synced /api/get in 1 request',
        () async {
      final List<({String videoId, String title, String channel, int duration, String expectedArtist, String expectedTrack, String yaml})>
          cases = <({String videoId, String title, String channel, int duration, String expectedArtist, String expectedTrack, String yaml})>[
        (
          videoId: 'u9raS7-NisU',
          title: 'Taylor Swift - Daylight (Official Audio)',
          channel: 'Taylor Swift',
          duration: 294,
          expectedArtist: 'Taylor Swift',
          expectedTrack: 'Daylight',
          yaml: '''
version: '1.0'
lines:
- text: My love was as cruel as the cities I lived in
  start_ms: 120
  end_ms: 7420
  words:
  - text: 'My '
    start_ms: 120
  - text: 'love'
    start_ms: 398
''',
        ),
        (
          videoId: '8ORKG0i07Dc',
          title: 'Tate McRae - Just Keep Watching (From F1® The Movie) [Official Audio]',
          channel: 'F1 The Album',
          duration: 143,
          expectedArtist: 'Tate McRae',
          expectedTrack: 'Just Keep Watching',
          yaml: '''
version: '1.0'
lines:
- text: Oh
  start_ms: 6796
  end_ms: 7023
  words:
  - text: Oh
    start_ms: 6796
''',
        ),
      ];

      for (final c in cases) {
        int requests = 0;
        final MockClient mock = MockClient((http.Request req) async {
          requests++;
          expect(req.url.path, equals('/api/get'));
          expect(req.url.queryParameters['artist_name'], equals(c.expectedArtist));
          expect(req.url.queryParameters['track_name'], equals(c.expectedTrack));
          expect(req.url.queryParameters['duration'], equals(c.duration.toString()));
          return http.Response.bytes(
            utf8.encode(
              jsonEncode(<String, Object?>{
                'trackName': c.expectedTrack,
                'artistName': c.expectedArtist,
                'duration': c.duration,
                'hasWordSync': true,
                'lyricsfile': c.yaml,
              }),
            ),
            200,
            headers: <String, String>{'content-type': 'application/json'},
          );
        });

        final LrcLibClient client = LrcLibClient(client: mock);
        final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
          videoId: c.videoId,
          title: c.title,
          channelName: c.channel,
          durationSec: c.duration,
        );

        expect(requests, equals(1), reason: c.videoId);
        expect(lyrics, isNotNull, reason: c.videoId);
        expect(
          lyrics!.granularity,
          equals(LyricsTimingGranularity.wordSynced),
          reason: c.videoId,
        );
      }
    });
  });

  group('Enhanced LRC & word estimation', () {
    test('parses inline word/syllable tags, offset, trailing end tag, and chorus shift',
        () {
      const String elrc = '''
[offset:200]
[00:01.00][00:10.00]<00:01.00>Me<00:01.20>mo<00:01.40>ries <00:01.80>stay<00:02.30>
[00:03.00]Plain line
''';

      final List<LyricLine> lines = parseLrc(elrc);
      expect(lines.length, equals(3));

      expect(lines[0].timestampMs, equals(1200));
      expect(lines[0].text, equals('Memories stay'));
      expect(lines[0].hasWordTimings, isTrue);
      expect(lines[0].words.length, equals(4));
      expect(lines[0].words[0].startMs, equals(1200));
      expect(lines[0].words[0].endMs, equals(1400));
      expect(lines[0].words[3].startMs, equals(2000));
      expect(lines[0].words[3].endMs, equals(2500));
      expect(lines[0].endTimestampMs, equals(2500));

      expect(lines[1].timestampMs, equals(3200));
      expect(lines[1].hasWordTimings, isFalse);

      // Repeated chorus shifted by +9000 ms (10200 - 1200).
      expect(lines[2].timestampMs, equals(10200));
      expect(lines[2].words[0].startMs, equals(10200));
      expect(lines[2].words[3].endMs, equals(11500));
    });

    test('estimates syllable-weighted word spans and clamps long breaks', () {
      const List<LyricLine> lines = <LyricLine>[
        LyricLine(timestampMs: 1000, text: 'I believe, tomorrow!'),
        LyricLine(timestampMs: 25000, text: 'Next verse'),
      ];

      final List<LyricWord> words = estimateWordsForLine(lines, 0);
      expect(words.length, equals(3));
      expect(
        words.map((LyricWord w) => w.text).join(),
        equals('I believe, tomorrow!'),
      );
      expect(words.first.startMs, equals(1000));
      // Clamped to max(1800, 3 * 750) = 2250 ms instead of stretching to 25000.
      expect(words.last.endMs, equals(3250));
      // Longer syllable/punctuation tokens receive longer duration than "I ".
      final int firstDur = words[0].endMs - words[0].startMs;
      final int thirdDur = words[2].endMs - words[2].startMs;
      expect(thirdDur, greaterThan(firstDur));

      // Monotonic non-overlapping spans.
      for (int i = 1; i < words.length; i++) {
        expect(words[i].startMs, equals(words[i - 1].endMs));
        expect(words[i].endMs, greaterThanOrEqualTo(words[i].startMs));
      }
    });
  });
}
