import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/core/constants.dart';
import 'package:stagecast/data/youtube/stream_extractor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('toUserFacingErrorMessage', () {
    test('returns StreamExtractionException message directly', () {
      expect(
        toUserFacingErrorMessage(
          const StreamExtractionException('This video is private.'),
          fallback: 'Fallback',
        ),
        equals('This video is private.'),
      );
    });

    test('hides raw unexpected exception text behind fallback', () {
      expect(
        toUserFacingErrorMessage(
          ArgumentError('No host specified in URI '),
          fallback: 'Could not load this song. Please try again.',
        ),
        equals('Could not load this song. Please try again.'),
      );
    });
  });

  group('hasValidStreamUrl', () {
    test('accepts absolute http and https URLs with a host', () {
      expect(hasValidStreamUrl('https://cdn.example.com/v.mp4'), isTrue);
      expect(hasValidStreamUrl('http://192.168.1.5:8080/a.m4a'), isTrue);
    });

    test('rejects empty, relative, hostless, and non-http URLs', () {
      expect(hasValidStreamUrl(''), isFalse);
      expect(hasValidStreamUrl('   '), isFalse);
      expect(hasValidStreamUrl('/relative/path'), isFalse);
      expect(hasValidStreamUrl('https://'), isFalse);
      expect(hasValidStreamUrl('file:///tmp/video.mp4'), isFalse);
      expect(hasValidStreamUrl('ftp://cdn.example.com/v.mp4'), isFalse);
    });
  });

  group('buildYoutubeSearchQuery', () {
    test('appends karaoke when karaokeOnly is true and missing', () {
      expect(
        buildYoutubeSearchQuery('Bohemian Rhapsody', karaokeOnly: true),
        equals('Bohemian Rhapsody karaoke'),
      );
    });

    test('does not duplicate karaoke word when already present', () {
      expect(
        buildYoutubeSearchQuery('Bohemian Rhapsody Karaoke', karaokeOnly: true),
        equals('Bohemian Rhapsody Karaoke'),
      );
      expect(
        buildYoutubeSearchQuery('karaoke classics', karaokeOnly: true),
        equals('karaoke classics'),
      );
    });

    test('appends official audio when karaokeOnly is false and no variant is specified',
        () {
      expect(
        buildYoutubeSearchQuery('Bohemian Rhapsody', karaokeOnly: false),
        equals('Bohemian Rhapsody official audio'),
      );
      expect(
        buildYoutubeSearchQuery('Video Games', karaokeOnly: false),
        equals('Video Games official audio'),
      );
      expect(
        buildYoutubeSearchQuery('Live While Were Young', karaokeOnly: false),
        equals('Live While Were Young official audio'),
      );
    });

    test('does not append official audio when audio or explicit variant is present',
        () {
      expect(
        buildYoutubeSearchQuery(
          'Blinding Lights Official Audio',
          karaokeOnly: false,
        ),
        equals('Blinding Lights Official Audio'),
      );
      expect(
        buildYoutubeSearchQuery('Blinding Lights audio', karaokeOnly: false),
        equals('Blinding Lights audio'),
      );
      expect(
        buildYoutubeSearchQuery(
          'popular songs official audio',
          karaokeOnly: false,
        ),
        equals('popular songs official audio'),
      );
      expect(
        buildYoutubeSearchQuery('Thriller music video', karaokeOnly: false),
        equals('Thriller music video'),
      );
      expect(
        buildYoutubeSearchQuery('Song official video', karaokeOnly: false),
        equals('Song official video'),
      );
      expect(
        buildYoutubeSearchQuery('Song lyric video', karaokeOnly: false),
        equals('Song lyric video'),
      );
      expect(
        buildYoutubeSearchQuery('Bohemian Rhapsody lyrics', karaokeOnly: false),
        equals('Bohemian Rhapsody lyrics'),
      );
      expect(
        buildYoutubeSearchQuery('Song visualizer', karaokeOnly: false),
        equals('Song visualizer'),
      );
      expect(
        buildYoutubeSearchQuery('Song MV', karaokeOnly: false),
        equals('Song MV'),
      );
      expect(
        buildYoutubeSearchQuery('Song karaoke', karaokeOnly: false),
        equals('Song karaoke'),
      );
      expect(
        buildYoutubeSearchQuery('Song instrumental', karaokeOnly: false),
        equals('Song instrumental'),
      );
    });

    test('returns empty string for blank input', () {
      expect(buildYoutubeSearchQuery('   ', karaokeOnly: true), isEmpty);
      expect(buildYoutubeSearchQuery('', karaokeOnly: false), isEmpty);
    });
  });

  group('videoCodecPriority', () {
    test('ranks H.264 > VP9 > other > AV1', () {
      expect(videoCodecPriority('avc1.640028'), equals(3));
      expect(videoCodecPriority('h264'), equals(3));
      expect(videoCodecPriority('vp09.00.40.08'), equals(2));
      expect(videoCodecPriority('vp9'), equals(2));
      expect(videoCodecPriority('mp4v.20.9'), equals(1));
      expect(videoCodecPriority('av01.0.08M.08'), equals(0));
    });
  });

  group('selectDongleSafeStreams', () {
    final DateTime fixedNow = DateTime.utc(2026, 12, 21, 5, 0);

    test('filters out >1080p and >30fps and selects 1080p30 + highest audio', () {
      final ResolvedStream result = selectDongleSafeStreams(
        videoId: 'vid-1',
        now: fixedNow,
        videoOnlyStreams: const <VideoStreamCandidate>[
          VideoStreamCandidate(
            url: 'https://cdn/2160p30.mp4',
            width: 3840,
            height: 2160,
            fps: 30,
            codec: 'avc1.640033',
            bitrateBps: 18000000,
            isMuxed: false,
          ),
          VideoStreamCandidate(
            url: 'https://cdn/1440p30.mp4',
            width: 2560,
            height: 1440,
            fps: 30,
            codec: 'vp09.00.50.08',
            bitrateBps: 10000000,
            isMuxed: false,
          ),
          VideoStreamCandidate(
            url: 'https://cdn/1080p60.mp4',
            width: 1920,
            height: 1080,
            fps: 60,
            codec: 'avc1.64002a',
            bitrateBps: 6000000,
            isMuxed: false,
          ),
          VideoStreamCandidate(
            url: 'https://cdn/1080p30-h264.mp4',
            width: 1920,
            height: 1080,
            fps: 30,
            codec: 'avc1.640028',
            bitrateBps: 3500000,
            isMuxed: false,
          ),
          VideoStreamCandidate(
            url: 'https://cdn/720p30-h264.mp4',
            width: 1280,
            height: 720,
            fps: 30,
            codec: 'avc1.4d401f',
            bitrateBps: 2000000,
            isMuxed: false,
          ),
        ],
        audioOnlyStreams: const <AudioStreamCandidate>[
          AudioStreamCandidate(
            url: 'https://cdn/audio-low.m4a',
            codec: 'mp4a.40.2',
            bitrateBps: 128000,
            isDefaultTrack: true,
          ),
          AudioStreamCandidate(
            url: 'https://cdn/audio-high-default.opus',
            codec: 'opus',
            bitrateBps: 160000,
            isDefaultTrack: true,
          ),
          AudioStreamCandidate(
            url: 'https://cdn/audio-alt-lang-higher.opus',
            codec: 'opus',
            bitrateBps: 256000,
            isDefaultTrack: false,
          ),
        ],
      );

      expect(result.videoUrl, equals('https://cdn/1080p30-h264.mp4'));
      expect(result.audioUrl, equals('https://cdn/audio-high-default.opus'));
      expect(result.videoWidth, equals(1920));
      expect(result.videoHeight, equals(1080));
      expect(result.fps, equals(30));
      expect(result.isMerged, isTrue);
      expect(result.audioBitrateBps, equals(160000));
      expect(result.extractedAt, equals(fixedNow));
    });

    test('prefers H.264/VP9 over AV1 even when AV1 has higher res and bitrate', () {
      final ResolvedStream result = selectDongleSafeStreams(
        videoId: 'vid-codec',
        now: fixedNow,
        videoOnlyStreams: const <VideoStreamCandidate>[
          VideoStreamCandidate(
            url: 'https://cdn/1080p30-av1.mp4',
            width: 1920,
            height: 1080,
            fps: 30,
            codec: 'av01.0.08M.08',
            bitrateBps: 9000000,
            isMuxed: false,
          ),
          VideoStreamCandidate(
            url: 'https://cdn/720p30-vp9.webm',
            width: 1280,
            height: 720,
            fps: 30,
            codec: 'vp09.00.31.08',
            bitrateBps: 1800000,
            isMuxed: false,
          ),
        ],
        audioOnlyStreams: const <AudioStreamCandidate>[
          AudioStreamCandidate(
            url: 'https://cdn/audio.m4a',
            codec: 'mp4a.40.2',
            bitrateBps: 128000,
            isDefaultTrack: true,
          ),
        ],
      );

      expect(result.videoUrl, equals('https://cdn/720p30-vp9.webm'));
      expect(result.videoCodec, equals('vp09.00.31.08'));
    });

    test('prefers H.264 over VP9 on exact resolution and fps tie', () {
      final ResolvedStream result = selectDongleSafeStreams(
        videoId: 'vid-tie',
        now: fixedNow,
        videoOnlyStreams: const <VideoStreamCandidate>[
          VideoStreamCandidate(
            url: 'https://cdn/1080p30-vp9.webm',
            width: 1920,
            height: 1080,
            fps: 30,
            codec: 'vp09.00.40.08',
            bitrateBps: 4000000,
            isMuxed: false,
          ),
          VideoStreamCandidate(
            url: 'https://cdn/1080p30-h264.mp4',
            width: 1920,
            height: 1080,
            fps: 30,
            codec: 'avc1.640028',
            bitrateBps: 3000000,
            isMuxed: false,
          ),
        ],
        audioOnlyStreams: const <AudioStreamCandidate>[
          AudioStreamCandidate(
            url: 'https://cdn/audio.m4a',
            codec: 'mp4a.40.2',
            bitrateBps: 128000,
            isDefaultTrack: true,
          ),
        ],
      );

      expect(result.videoUrl, equals('https://cdn/1080p30-h264.mp4'));
    });

    test('falls back to non-default audio when no default track exists', () {
      final ResolvedStream result = selectDongleSafeStreams(
        videoId: 'vid-audio-fallback',
        now: fixedNow,
        videoOnlyStreams: const <VideoStreamCandidate>[
          VideoStreamCandidate(
            url: 'https://cdn/720p30.mp4',
            width: 1280,
            height: 720,
            fps: 30,
            codec: 'avc1.4d401f',
            bitrateBps: 1500000,
            isMuxed: false,
          ),
        ],
        audioOnlyStreams: const <AudioStreamCandidate>[
          AudioStreamCandidate(
            url: 'https://cdn/audio-96.m4a',
            codec: 'mp4a.40.2',
            bitrateBps: 96000,
            isDefaultTrack: false,
          ),
          AudioStreamCandidate(
            url: 'https://cdn/audio-192.opus',
            codec: 'opus',
            bitrateBps: 192000,
            isDefaultTrack: false,
          ),
        ],
      );

      expect(result.audioUrl, equals('https://cdn/audio-192.opus'));
    });

    test('falls back to compliant muxed stream when adaptive pair is missing', () {
      final ResolvedStream result = selectDongleSafeStreams(
        videoId: 'vid-muxed',
        now: fixedNow,
        videoOnlyStreams: const <VideoStreamCandidate>[],
        audioOnlyStreams: const <AudioStreamCandidate>[],
        muxedStreams: const <VideoStreamCandidate>[
          VideoStreamCandidate(
            url: 'https://cdn/360p-muxed.mp4',
            width: 640,
            height: 360,
            fps: 30,
            codec: 'avc1.42001E',
            bitrateBps: 800000,
            isMuxed: true,
          ),
        ],
      );

      expect(result.videoUrl, equals('https://cdn/360p-muxed.mp4'));
      expect(result.audioUrl, isNull);
      expect(result.isMerged, isFalse);
    });

    test('throws StreamExtractionException when only >1080p or >30fps exist', () {
      expect(
        () => selectDongleSafeStreams(
          videoId: 'vid-unsafe',
          now: fixedNow,
          videoOnlyStreams: const <VideoStreamCandidate>[
            VideoStreamCandidate(
              url: 'https://cdn/4k.mp4',
              width: 3840,
              height: 2160,
              fps: 30,
              codec: 'vp09',
              bitrateBps: 15000000,
              isMuxed: false,
            ),
            VideoStreamCandidate(
              url: 'https://cdn/1080p60.mp4',
              width: 1920,
              height: 1080,
              fps: 60,
              codec: 'avc1',
              bitrateBps: 6000000,
              isMuxed: false,
            ),
          ],
          audioOnlyStreams: const <AudioStreamCandidate>[
            AudioStreamCandidate(
              url: 'https://cdn/audio.m4a',
              codec: 'mp4a.40.2',
              bitrateBps: 128000,
              isDefaultTrack: true,
            ),
          ],
        ),
        throwsA(isA<StreamExtractionException>()),
      );
    });

    test('ignores candidates with empty or hostless URLs', () {
      final ResolvedStream result = selectDongleSafeStreams(
        videoId: 'vid-hostless',
        now: fixedNow,
        videoOnlyStreams: const <VideoStreamCandidate>[
          VideoStreamCandidate(
            url: '',
            width: 1920,
            height: 1080,
            fps: 30,
            codec: 'avc1.640028',
            bitrateBps: 5000000,
            isMuxed: false,
          ),
          VideoStreamCandidate(
            url: '/missing-host',
            width: 1920,
            height: 1080,
            fps: 30,
            codec: 'avc1.640028',
            bitrateBps: 4000000,
            isMuxed: false,
          ),
          VideoStreamCandidate(
            url: 'https://cdn.example.com/720p30.mp4',
            width: 1280,
            height: 720,
            fps: 30,
            codec: 'avc1.4d401f',
            bitrateBps: 2000000,
            isMuxed: false,
          ),
        ],
        audioOnlyStreams: const <AudioStreamCandidate>[
          AudioStreamCandidate(
            url: 'https://',
            codec: 'opus',
            bitrateBps: 256000,
            isDefaultTrack: true,
          ),
          AudioStreamCandidate(
            url: 'https://cdn.example.com/audio.m4a',
            codec: 'mp4a.40.2',
            bitrateBps: 128000,
            isDefaultTrack: true,
          ),
        ],
      );

      expect(result.videoUrl, equals('https://cdn.example.com/720p30.mp4'));
      expect(result.audioUrl, equals('https://cdn.example.com/audio.m4a'));
    });

    test('honors lower maxVideoHeight cap (720p/480p) and clamps above 1080p', () {
      const List<VideoStreamCandidate> videos = <VideoStreamCandidate>[
        VideoStreamCandidate(
          url: 'https://cdn/2160p30.mp4',
          width: 3840,
          height: 2160,
          fps: 30,
          codec: 'avc1.640033',
          bitrateBps: 18000000,
          isMuxed: false,
        ),
        VideoStreamCandidate(
          url: 'https://cdn/1080p30.mp4',
          width: 1920,
          height: 1080,
          fps: 30,
          codec: 'avc1.640028',
          bitrateBps: 3500000,
          isMuxed: false,
        ),
        VideoStreamCandidate(
          url: 'https://cdn/720p30.mp4',
          width: 1280,
          height: 720,
          fps: 30,
          codec: 'avc1.4d401f',
          bitrateBps: 2000000,
          isMuxed: false,
        ),
        VideoStreamCandidate(
          url: 'https://cdn/480p30.mp4',
          width: 854,
          height: 480,
          fps: 30,
          codec: 'avc1.4d401e',
          bitrateBps: 1000000,
          isMuxed: false,
        ),
      ];
      const List<AudioStreamCandidate> audios = <AudioStreamCandidate>[
        AudioStreamCandidate(
          url: 'https://cdn/audio.m4a',
          codec: 'mp4a.40.2',
          bitrateBps: 128000,
          isDefaultTrack: true,
        ),
      ];

      expect(
        selectDongleSafeStreams(
          videoId: 'v-720',
          videoOnlyStreams: videos,
          audioOnlyStreams: audios,
          maxVideoHeight: 720,
          now: fixedNow,
        ).videoHeight,
        equals(720),
      );
      expect(
        selectDongleSafeStreams(
          videoId: 'v-480',
          videoOnlyStreams: videos,
          audioOnlyStreams: audios,
          maxVideoHeight: 480,
          now: fixedNow,
        ).videoHeight,
        equals(480),
      );
      expect(
        selectDongleSafeStreams(
          videoId: 'v-clamped',
          videoOnlyStreams: videos,
          audioOnlyStreams: audios,
          maxVideoHeight: 2160,
          now: fixedNow,
        ).videoHeight,
        equals(1080),
      );
    });
  });

  group('NewPipeStreamExtractor', () {
    const MethodChannel channel = MethodChannel(kExtractorMethodChannel);
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('search invokes native channel with normalized query', () async {
      MethodCall? capturedCall;
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        capturedCall = call;
        return <Map<String, Object?>>[
          <String, Object?>{
            'videoId': '9Lxm0iSnKNc',
            'title': 'Bohemian Rhapsody Karaoke',
            'channelName': 'Sing King',
            'durationSec': 375,
            'thumbnailUrl': 'https://i.ytimg.com/vi/9Lxm0iSnKNc/mqdefault.jpg',
          },
        ];
      });

      const NewPipeStreamExtractor extractor =
          NewPipeStreamExtractor(methodChannel: channel);
      final List<YoutubeTrack> tracks = await extractor.search(
        'Bohemian Rhapsody',
        karaokeOnly: true,
        limit: 15,
      );

      expect(capturedCall?.method, equals('search'));
      expect(
        capturedCall?.arguments,
        equals(<String, Object?>{
          'query': 'Bohemian Rhapsody karaoke',
          'limit': 15,
        }),
      );
      expect(tracks, hasLength(1));
      expect(tracks.first.videoId, equals('9Lxm0iSnKNc'));
      expect(tracks.first.durationSec, equals(375));
    });

    test('search invokes native channel with official audio for non-karaoke queries',
        () async {
      MethodCall? capturedCall;
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        capturedCall = call;
        return <Map<String, Object?>>[
          <String, Object?>{
            'videoId': 'fJ9rUzIMcZQ',
            'title': 'Bohemian Rhapsody (Official Audio)',
            'channelName': 'Queen Official',
            'durationSec': 355,
            'thumbnailUrl': 'https://i.ytimg.com/vi/fJ9rUzIMcZQ/mqdefault.jpg',
          },
        ];
      });

      const NewPipeStreamExtractor extractor =
          NewPipeStreamExtractor(methodChannel: channel);
      final List<YoutubeTrack> tracks = await extractor.search(
        'Bohemian Rhapsody',
        karaokeOnly: false,
        limit: 12,
      );

      expect(capturedCall?.method, equals('search'));
      expect(
        capturedCall?.arguments,
        equals(<String, Object?>{
          'query': 'Bohemian Rhapsody official audio',
          'limit': 12,
        }),
      );
      expect(tracks, hasLength(1));
      expect(tracks.first.videoId, equals('fJ9rUzIMcZQ'));
    });

    test('searchPage invokes native channel with optional pageToken and parses nextPageToken',
        () async {
      final List<MethodCall> capturedCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        capturedCalls.add(call);
        final Map<Object?, Object?> args =
            call.arguments as Map<Object?, Object?>;
        if (args['pageToken'] == null) {
          return <String, Object?>{
            'items': <Map<String, Object?>>[
              <String, Object?>{
                'videoId': 'p1-1',
                'title': 'Page 1 Song',
                'channelName': 'Channel A',
                'durationSec': 210,
                'thumbnailUrl': 'https://i.ytimg.com/vi/p1-1/mqdefault.jpg',
              },
            ],
            'nextPageToken': '{"url":"https://www.youtube.com/youtubei/v1/search"}',
          };
        }
        return <String, Object?>{
          'items': <Map<String, Object?>>[
            <String, Object?>{
              'videoId': 'p2-1',
              'title': 'Page 2 Song',
              'channelName': 'Channel B',
              'durationSec': 195,
              'thumbnailUrl': 'https://i.ytimg.com/vi/p2-1/mqdefault.jpg',
            },
          ],
          'nextPageToken': '',
        };
      });

      const NewPipeStreamExtractor extractor =
          NewPipeStreamExtractor(methodChannel: channel);
      final YoutubeSearchPage firstPage = await extractor.searchPage(
        'popular karaoke',
        karaokeOnly: true,
        limit: 20,
      );
      expect(capturedCalls.single.method, equals('searchPage'));
      expect(
        capturedCalls.single.arguments,
        equals(<String, Object?>{
          'query': 'popular karaoke',
          'limit': 20,
        }),
      );
      expect(firstPage.tracks.map((YoutubeTrack t) => t.videoId), equals(<String>['p1-1']));
      expect(firstPage.hasMore, isTrue);
      expect(firstPage.nextPageToken, isNotNull);

      final YoutubeSearchPage secondPage = await extractor.searchPage(
        'popular karaoke',
        karaokeOnly: true,
        limit: 20,
        pageToken: firstPage.nextPageToken,
      );
      expect(
        capturedCalls.last.arguments,
        equals(<String, Object?>{
          'query': 'popular karaoke',
          'limit': 20,
          'pageToken': firstPage.nextPageToken,
        }),
      );
      expect(secondPage.tracks.map((YoutubeTrack t) => t.videoId), equals(<String>['p2-1']));
      expect(secondPage.hasMore, isFalse);
      expect(secondPage.nextPageToken, isNull);
    });

    test('resolveStreams parses candidates and applies dongle-safe selection',
        () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        expect(call.method, equals('resolveStreams'));
        expect(call.arguments, equals(<String, Object?>{'videoId': 'abc123'}));
        return <String, Object?>{
          'videoId': 'abc123',
          'videoOnly': <Map<String, Object?>>[
            <String, Object?>{
              'url': 'https://cdn.example.com/1080p60.mp4',
              'width': 1920,
              'height': 1080,
              'fps': 60,
              'codec': 'avc1.64002a',
              'bitrateBps': 6000000,
              'isMuxed': false,
            },
            <String, Object?>{
              'url': 'https://cdn.example.com/1080p30.mp4',
              'width': 1920,
              'height': 1080,
              'fps': 30,
              'codec': 'avc1.640028',
              'bitrateBps': 3500000,
              'isMuxed': false,
            },
          ],
          'audioOnly': <Map<String, Object?>>[
            <String, Object?>{
              'url': 'https://cdn.example.com/audio.m4a',
              'codec': 'mp4a.40.2',
              'bitrateBps': 128000,
              'isDefaultTrack': true,
            },
          ],
          'muxed': const <Map<String, Object?>>[],
        };
      });

      const NewPipeStreamExtractor extractor =
          NewPipeStreamExtractor(methodChannel: channel);
      final ResolvedStream stream = await extractor.resolveStreams('abc123');

      expect(stream.videoUrl, equals('https://cdn.example.com/1080p30.mp4'));
      expect(stream.audioUrl, equals('https://cdn.example.com/audio.m4a'));
      expect(stream.isMerged, isTrue);
    });

    test('wraps PlatformException into StreamExtractionException', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        throw PlatformException(
          code: 'EXTRACTION_ERROR',
          message: 'This video is unavailable on YouTube.',
        );
      });

      const NewPipeStreamExtractor extractor =
          NewPipeStreamExtractor(methodChannel: channel);
      expect(
        () => extractor.resolveStreams('bad-id'),
        throwsA(
          isA<StreamExtractionException>().having(
            (StreamExtractionException e) => e.message,
            'message',
            equals('This video is unavailable on YouTube.'),
          ),
        ),
      );
    });
  });

  group('RetryingStreamExtractor', () {
    test('retries transient extraction failures once and succeeds', () async {
      final _ScriptedExtractor inner = _ScriptedExtractor(<Object>[
        const StreamExtractionException('Connection timed out. Please try again.'),
        _resolvedFor('vid-ok'),
      ]);
      final RetryingStreamExtractor retrying = RetryingStreamExtractor(
        inner,
        retryDelay: Duration.zero,
      );

      final ResolvedStream stream = await retrying.resolveStreams('vid-ok');
      expect(inner.resolveCalls, equals(2));
      expect(stream.videoId, equals('vid-ok'));
    });

    test('does not retry permanent errors', () async {
      final _ScriptedExtractor inner = _ScriptedExtractor(<Object>[
        const StreamExtractionException('This video is private.'),
      ]);
      final RetryingStreamExtractor retrying = RetryingStreamExtractor(
        inner,
        retryDelay: Duration.zero,
      );

      await expectLater(
        () => retrying.resolveStreams('vid-priv'),
        throwsA(
          isA<StreamExtractionException>().having(
            (StreamExtractionException e) => e.message,
            'message',
            equals('This video is private.'),
          ),
        ),
      );
      expect(inner.resolveCalls, equals(1));
    });

    test('normalizes unexpected errors into TV-friendly StreamExtractionException',
        () async {
      final _ScriptedExtractor inner = _ScriptedExtractor(<Object>[
        ArgumentError('No host specified in URI'),
        ArgumentError('No host specified in URI'),
      ]);
      final RetryingStreamExtractor retrying = RetryingStreamExtractor(
        inner,
        retryDelay: Duration.zero,
      );

      await expectLater(
        () => retrying.resolveStreams('vid-bad'),
        throwsA(
          isA<StreamExtractionException>().having(
            (StreamExtractionException e) => e.message,
            'message',
            equals('Could not load this song. Please try again.'),
          ),
        ),
      );
      expect(inner.resolveCalls, equals(2));
    });
    test('search retries transient failures once and succeeds', () async {
      final _ScriptedExtractor inner = _ScriptedExtractor(
        const <Object>[],
        searchOutcomes: <Object>[
          const StreamExtractionException(
            'YouTube search failed. Please try again.',
          ),
          const <YoutubeTrack>[
            YoutubeTrack(
              videoId: 's-ok',
              title: 'Blinding Lights',
              channelName: 'The Weeknd',
              durationSec: 200,
              thumbnailUrl: 'https://i.ytimg.com/vi/s-ok/mqdefault.jpg',
            ),
          ],
        ],
      );
      final RetryingStreamExtractor retrying = RetryingStreamExtractor(
        inner,
        retryDelay: Duration.zero,
      );

      final List<YoutubeTrack> results = await retrying.search(
        'Blinding Lights',
        karaokeOnly: false,
      );
      expect(inner.searchCalls, equals(2));
      expect(results, hasLength(1));
      expect(results.single.videoId, equals('s-ok'));
    });

    test('search does not retry non-retryable errors', () async {
      final _ScriptedExtractor inner = _ScriptedExtractor(
        const <Object>[],
        searchOutcomes: const <Object>[
          StreamExtractionException(
            'Native NewPipeExtractor is only available on Android.',
          ),
        ],
      );
      final RetryingStreamExtractor retrying = RetryingStreamExtractor(
        inner,
        retryDelay: Duration.zero,
      );

      await expectLater(
        () => retrying.search('Blinding Lights', karaokeOnly: false),
        throwsA(
          isA<StreamExtractionException>().having(
            (StreamExtractionException e) => e.message,
            'message',
            equals('Native NewPipeExtractor is only available on Android.'),
          ),
        ),
      );
      expect(inner.searchCalls, equals(1));
    });

    test('search normalizes unexpected errors into TV-friendly StreamExtractionException',
        () async {
      final _ScriptedExtractor inner = _ScriptedExtractor(
        const <Object>[],
        searchOutcomes: <Object>[
          StateError('Unexpected null downloader'),
          StateError('Unexpected null downloader'),
        ],
      );
      final RetryingStreamExtractor retrying = RetryingStreamExtractor(
        inner,
        retryDelay: Duration.zero,
      );

      await expectLater(
        () => retrying.search('Blinding Lights', karaokeOnly: false),
        throwsA(
          isA<StreamExtractionException>().having(
            (StreamExtractionException e) => e.message,
            'message',
            equals('YouTube search failed. Please try again.'),
          ),
        ),
      );
      expect(inner.searchCalls, equals(2));
    });

    test('searchPage retries transient failures once and does not retry permanent errors',
        () async {
      final _ScriptedExtractor retryInner = _ScriptedExtractor(
        const <Object>[],
        searchPageOutcomes: <Object>[
          const StreamExtractionException(
            'Connection timed out. Please try again.',
          ),
          const YoutubeSearchPage(
            tracks: <YoutubeTrack>[
              YoutubeTrack(
                videoId: 'pg-ok',
                title: 'Next Page Hit',
                channelName: 'Sing King',
                durationSec: 215,
                thumbnailUrl: 'https://i.ytimg.com/vi/pg-ok/mqdefault.jpg',
              ),
            ],
            nextPageToken: 'tok-2',
          ),
        ],
      );
      final RetryingStreamExtractor retrying = RetryingStreamExtractor(
        retryInner,
        retryDelay: Duration.zero,
      );
      final YoutubeSearchPage page = await retrying.searchPage(
        'popular karaoke',
        karaokeOnly: true,
        pageToken: 'tok-1',
      );
      expect(retryInner.searchPageCalls, equals(2));
      expect(page.tracks.single.videoId, equals('pg-ok'));
      expect(page.nextPageToken, equals('tok-2'));

      final _ScriptedExtractor permanentInner = _ScriptedExtractor(
        const <Object>[],
        searchPageOutcomes: const <Object>[
          StreamExtractionException(
            'Native NewPipeExtractor is only available on Android.',
          ),
        ],
      );
      final RetryingStreamExtractor permanentRetrying = RetryingStreamExtractor(
        permanentInner,
        retryDelay: Duration.zero,
      );
      await expectLater(
        () => permanentRetrying.searchPage('popular karaoke', pageToken: 'tok-1'),
        throwsA(isA<StreamExtractionException>()),
      );
      expect(permanentInner.searchPageCalls, equals(1));
    });
  });
}

ResolvedStream _resolvedFor(String videoId) => ResolvedStream(
      videoId: videoId,
      videoUrl: 'https://cdn/$videoId/video.mp4',
      audioUrl: 'https://cdn/$videoId/audio.opus',
      videoWidth: 1920,
      videoHeight: 1080,
      fps: 30,
      videoCodec: 'avc1.640028',
      audioCodec: 'opus',
      audioBitrateBps: 160000,
      isMerged: true,
      extractedAt: DateTime.utc(2026, 12, 21),
    );

class _ScriptedExtractor implements StreamExtractorRepository {
  _ScriptedExtractor(
    this.outcomes, {
    this.searchOutcomes = const <Object>[],
    this.searchPageOutcomes = const <Object>[],
  });

  final List<Object> outcomes;
  final List<Object> searchOutcomes;
  final List<Object> searchPageOutcomes;
  int resolveCalls = 0;
  int searchCalls = 0;
  int searchPageCalls = 0;

  @override
  Future<List<YoutubeTrack>> search(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
  }) async {
    if (searchOutcomes.isEmpty) {
      return const <YoutubeTrack>[];
    }
    final Object outcome = searchOutcomes[searchCalls++];
    if (outcome is List<YoutubeTrack>) return outcome;
    throw outcome;
  }

  @override
  Future<YoutubeSearchPage> searchPage(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
    String? pageToken,
  }) async {
    if (searchPageOutcomes.isEmpty) {
      return YoutubeSearchPage(
        tracks: await search(query, karaokeOnly: karaokeOnly, limit: limit),
      );
    }
    final Object outcome = searchPageOutcomes[searchPageCalls++];
    if (outcome is YoutubeSearchPage) return outcome;
    throw outcome;
  }

  @override
  Future<ResolvedStream> resolveStreams(String videoId) async {
    final Object outcome = outcomes[resolveCalls++];
    if (outcome is ResolvedStream) return outcome;
    throw outcome;
  }
}
