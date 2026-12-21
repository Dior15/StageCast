import 'dart:convert';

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
    test('returns synced lyrics from /api/get and caches by videoId', () async {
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
            'syncedLyrics': '[00:01.00]Is this the real life?\n[00:04.00]Is this just fantasy?',
          }),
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
      expect(requestCount, equals(1));
      expect(first!.activeLineAt(1500), equals('Is this the real life?'));
      expect(first.nextLineAt(1500), equals('Is this just fantasy?'));
    });

    test('falls back to /api/search and picks closest duration match', () async {
      final List<String> paths = <String>[];
      final MockClient mock = MockClient((http.Request req) async {
        paths.add(req.url.path);
        if (req.url.path == '/api/get') {
          return http.Response('Not found', 404);
        }
        return http.Response(
          jsonEncode(<Map<String, Object?>>[
            <String, Object?>{
              'trackName': 'Wrong Edit',
              'artistName': 'The Killers',
              'duration': 120,
              'syncedLyrics': '[00:01.00]Wrong lyrics',
            },
            <String, Object?>{
              'trackName': 'No Sync',
              'artistName': 'The Killers',
              'duration': 222,
              'syncedLyrics': null,
            },
            <String, Object?>{
              'trackName': 'Mr. Brightside',
              'artistName': 'The Killers',
              'duration': 223,
              'syncedLyrics': '[00:02.00]Coming out of my cage',
            },
          ]),
          200,
          headers: <String, String>{'content-type': 'application/json'},
        );
      });

      final LrcLibClient client = LrcLibClient(client: mock);
      final SyncedLyrics? lyrics = await client.fetchSyncedLyrics(
        videoId: 'yt-mb',
        title: 'The Killers - Mr. Brightside (Lyrics)',
        durationSec: 222,
      );

      expect(paths, equals(<String>['/api/get', '/api/search']));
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
  });
}
