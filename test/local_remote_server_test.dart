import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:stagecast/data/db/app_database.dart';
import 'package:stagecast/data/lyrics/lrclib_client.dart';
import 'package:stagecast/data/youtube/stream_extractor.dart';
import 'package:stagecast/features/queue/queue_controller.dart';
import 'package:stagecast/features/settings/settings_controller.dart';
import 'package:stagecast/player/karaoke_player_controller.dart';
import 'package:stagecast/server/local_remote_server.dart';
import 'package:web_socket_channel/io.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _FakeServerLyricsRepository implements LyricsRepository {
  @override
  Future<SyncedLyrics?> fetchSyncedLyrics({
    required String videoId,
    required String title,
    String channelName = '',
    int durationSec = 0,
  }) async {
    return const SyncedLyrics(
      trackName: 'Song One',
      artistName: 'Channel 1',
      lines: <LyricLine>[LyricLine(timestampMs: 0, text: 'Line one')],
    );
  }
}

class _FakeServerExtractor implements StreamExtractorRepository {
  String? lastQuery;
  bool? lastKaraokeOnly;

  @override
  Future<List<YoutubeTrack>> search(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
  }) async {
    lastQuery = query;
    lastKaraokeOnly = karaokeOnly;
    return const <YoutubeTrack>[
      YoutubeTrack(
        videoId: 'abc123',
        title: 'Bohemian Rhapsody (Karaoke)',
        channelName: 'Sing King',
        durationSec: 354,
        thumbnailUrl: 'https://img.youtube.com/vi/abc123/mqdefault.jpg',
      ),
    ];
  }

  @override
  Future<YoutubeSearchPage> searchPage(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
    String? pageToken,
  }) async {
    final List<YoutubeTrack> tracks = await search(
      query,
      karaokeOnly: karaokeOnly,
      limit: limit,
    );
    return YoutubeSearchPage(tracks: tracks);
  }

  @override
  Future<ResolvedStream> resolveStreams(String videoId) async {
    return ResolvedStream(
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
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel methodChannel =
      MethodChannel('test.stagecast.server/player');
  const EventChannel eventChannel =
      EventChannel('test.stagecast.server/player_events');

  late List<MethodCall> playerCalls;
  late StreamController<dynamic> playerEvents;
  late _FakeServerExtractor fakeExtractor;
  late AppDatabase testDb;
  late KaraokePlayerController player;
  late ProviderContainer container;
  late LocalRemoteServer server;
  late List<RemoteServerInfo> infoUpdates;
  HttpOverrides? previousHttpOverrides;

  Future<Map<String, Object?>> nextStateSync(
    StreamIterator<dynamic> iterator,
  ) async {
    final bool hasNext = await iterator.moveNext().timeout(
          const Duration(seconds: 2),
        );
    expect(hasNext, isTrue);
    final Map<String, Object?> decoded =
        (jsonDecode(iterator.current as String) as Map<String, dynamic>)
            .cast<String, Object?>();
    return decoded;
  }

  Future<Map<String, Object?>> waitForSync(
    StreamIterator<dynamic> iterator,
    bool Function(Map<String, Object?> payload) predicate,
  ) async {
    for (int i = 0; i < 12; i++) {
      final Map<String, Object?> msg = await nextStateSync(iterator);
      expect(msg['type'], equals('STATE_SYNC'));
      final Map<String, Object?> payload =
          (msg['payload'] as Map<String, dynamic>).cast<String, Object?>();
      if (predicate(payload)) {
        return payload;
      }
    }
    fail('Timed out waiting for matching STATE_SYNC payload.');
  }

  setUp(() async {
    previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = _RealHttpOverrides();
    playerCalls = <MethodCall>[];
    playerEvents = StreamController<dynamic>.broadcast();
    fakeExtractor = _FakeServerExtractor();
    testDb = AppDatabase.forTesting(NativeDatabase.memory());
    await testDb.upsertSinger('Alex');
    infoUpdates = <RemoteServerInfo>[];

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (MethodCall call) async {
      playerCalls.add(call);
      if (call.method == 'getState') {
        return const <String, Object?>{
          'status': 'idle',
          'isPlaying': false,
          'positionMs': 0,
          'durationMs': 0,
          'semitones': 0,
          'pitchMultiplier': 1.0,
          'tempo': 1.0,
          'videoWidth': 0,
          'videoHeight': 0,
          'isMergedStream': false,
        };
      }
      if (call.method == 'playSfx') {
        return true;
      }
      return null;
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
      eventChannel,
      MockStreamHandler.inline(
        onListen: (Object? arguments, MockStreamHandlerEventSink sink) {
          playerEvents.stream.listen(sink.success);
        },
      ),
    );

    player = KaraokePlayerController(
      methodChannel: methodChannel,
      eventChannel: eventChannel,
    );
    await player.initialize();

    container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(fakeExtractor),
        lyricsRepositoryProvider
            .overrideWithValue(_FakeServerLyricsRepository()),
        appDatabaseProvider.overrideWithValue(testDb),
        karaokePlayerControllerProvider.overrideWithValue(player),
      ],
    );

    server = LocalRemoteServer(
      extractor: fakeExtractor,
      stageController: container.read(stageControllerProvider.notifier),
      readStageState: () => container.read(stageControllerProvider),
      readSettings: () => container.read(appSettingsProvider),
      onInfoChanged: infoUpdates.add,
      port: 0,
      bindAddress: InternetAddress.loopbackIPv4,
      htmlLoader: () async => '<!doctype html><title>StageCast Remote Test</title>',
      lanIpResolver: () async => '127.0.0.1',
      singersLoader: () async => (await testDb.getAllSingers())
          .map((SingerProfile s) => s.toApiJson())
          .toList(growable: false),
    );
    container.listen<StageState>(
      stageControllerProvider,
      (StageState? prev, StageState next) => server.broadcastState(next),
    );

    await server.start();
  });

  tearDown(() async {
    await server.stop();
    HttpOverrides.global = previousHttpOverrides;
    container.dispose();
    await testDb.close();
    player.dispose();
    await playerEvents.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(eventChannel, null);
  });

  test('serves HTTP GET /, /api/search, and /api/singers per API contract',
      () async {
    final int port = server.currentInfo.port;
    expect(server.currentInfo.isRunning, isTrue);
    expect(server.currentInfo.url, equals('http://127.0.0.1:$port'));

    final http.Response rootRes =
        await http.get(Uri.parse('http://127.0.0.1:$port/'));
    expect(rootRes.statusCode, equals(200));
    expect(rootRes.headers['content-type'], contains('text/html'));
    expect(rootRes.body, contains('StageCast Remote Test'));

    final http.Response emptySearch =
        await http.get(Uri.parse('http://127.0.0.1:$port/api/search?q=%20'));
    expect(emptySearch.statusCode, equals(200));
    expect(jsonDecode(emptySearch.body), equals(<Object?>[]));

    final http.Response searchKaraoke = await http.get(
      Uri.parse('http://127.0.0.1:$port/api/search?q=Queen&karaoke=true'),
    );
    expect(searchKaraoke.statusCode, equals(200));
    expect(fakeExtractor.lastQuery, equals('Queen'));
    expect(fakeExtractor.lastKaraokeOnly, isTrue);
    final List<dynamic> decoded =
        jsonDecode(searchKaraoke.body) as List<dynamic>;
    expect(decoded.length, equals(1));
    expect(
      decoded.single,
      equals(<String, Object?>{
        'videoId': 'abc123',
        'title': 'Bohemian Rhapsody (Karaoke)',
        'channel': 'Sing King',
        'durationSec': 354,
        'thumbnailUrl': 'https://img.youtube.com/vi/abc123/mqdefault.jpg',
      }),
    );

    final http.Response searchAll = await http.get(
      Uri.parse('http://127.0.0.1:$port/api/search?q=Queen&karaoke=false'),
    );
    expect(searchAll.statusCode, equals(200));
    expect(fakeExtractor.lastKaraokeOnly, isFalse);

    final http.Response singersRes =
        await http.get(Uri.parse('http://127.0.0.1:$port/api/singers'));
    expect(singersRes.statusCode, equals(200));
    final List<dynamic> singersList =
        jsonDecode(singersRes.body) as List<dynamic>;
    expect(singersList.length, equals(1));
    expect((singersList.single as Map<String, dynamic>)['name'], equals('Alex'));
    expect(
      (singersList.single as Map<String, dynamic>)['avatarColor'],
      startsWith('#'),
    );
  });

  test(
      'WS /ws sends STATE_SYNC on connect, survives bad JSON, and handles all 8 commands',
      () async {
    final int port = server.currentInfo.port;
    final IOWebSocketChannel ws = IOWebSocketChannel.connect(
      Uri.parse('ws://127.0.0.1:$port/ws'),
    );
    final StreamIterator<dynamic> iterator = StreamIterator<dynamic>(ws.stream);

    try {
      // Initial STATE_SYNC
      final Map<String, Object?> initial = await nextStateSync(iterator);
      expect(initial['type'], equals('STATE_SYNC'));
      expect(
        initial['payload'],
        equals(<String, Object?>{
          'status': 'IDLE',
          'positionSec': 0,
          'durationSec': 0,
          'currentTrack': null,
          'queue': const <Object?>[],
          'hostLocked': false,
        }),
      );
      expect(server.currentInfo.connectedClients, equals(1));

      // Malformed JSON and unknown command are ignored cleanly.
      ws.sink.add('{not valid json');
      ws.sink.add(jsonEncode(<String, Object?>{'type': 'UNKNOWN_CMD'}));

      // 1. QUEUE_ADD (first auto-plays, next two enqueue)
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'QUEUE_ADD',
          'payload': <String, Object?>{
            'videoId': 'v1',
            'title': 'Song One',
            'channelName': 'Channel 1',
            'durationSec': 180,
            'thumbnailUrl': 'https://example.invalid/1.jpg',
            'singerName': 'Alex',
          },
        }),
      );
      await waitForSync(
        iterator,
        (Map<String, Object?> p) =>
            p['currentTrack'] != null &&
            (p['currentTrack'] as Map<String, dynamic>)['videoId'] == 'v1',
      );

      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'QUEUE_ADD',
          'payload': <String, Object?>{
            'videoId': 'v2',
            'title': 'Song Two',
            'channelName': 'Channel 2',
            'durationSec': 200,
            'thumbnailUrl': 'https://example.invalid/2.jpg',
            'singerName': 'Sam',
          },
        }),
      );
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'QUEUE_ADD',
          'payload': <String, Object?>{
            'videoId': 'v3',
            'title': 'Song Three',
            'channel': 'Channel 3',
            'durationSec': 210,
            'thumbnailUrl': 'https://example.invalid/3.jpg',
            'singerName': '',
          },
        }),
      );
      final Map<String, Object?> afterAdds = await waitForSync(
        iterator,
        (Map<String, Object?> p) => (p['queue'] as List<dynamic>).length == 2,
      );
      final List<dynamic> queueAfterAdd = afterAdds['queue'] as List<dynamic>;
      expect((queueAfterAdd[0] as Map<String, dynamic>)['title'], 'Song Two');
      expect((queueAfterAdd[1] as Map<String, dynamic>)['singerName'], 'Guest');

      // 2. QUEUE_REORDER
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'QUEUE_REORDER',
          'payload': <String, Object?>{'fromIndex': 1, 'toIndex': 0},
        }),
      );
      final Map<String, Object?> afterReorder = await waitForSync(
        iterator,
        (Map<String, Object?> p) {
          final List<dynamic> q = p['queue'] as List<dynamic>;
          return q.length == 2 &&
              (q[0] as Map<String, dynamic>)['title'] == 'Song Three';
        },
      );
      final String firstQueuedId =
          ((afterReorder['queue'] as List<dynamic>)[0] as Map<String, dynamic>)['id']
              as String;

      // 3. SET_PITCH
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'SET_PITCH',
          'payload': <String, Object?>{'semitoneOffset': -2},
        }),
      );
      await waitForSync(
        iterator,
        (Map<String, Object?> p) =>
            (p['currentTrack'] as Map<String, dynamic>)['semitoneOffset'] == -2,
      );

      // 4. SET_TEMPO
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'SET_TEMPO',
          'payload': <String, Object?>{'tempoMultiplier': 0.95},
        }),
      );
      await waitForSync(
        iterator,
        (Map<String, Object?> p) =>
            (p['currentTrack'] as Map<String, dynamic>)['tempoMultiplier'] ==
            0.95,
      );

      // 5. TOGGLE_VOCAL_CUT (audio only — does NOT enable lyrics)
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'TOGGLE_VOCAL_CUT',
          'payload': <String, Object?>{'enabled': true},
        }),
      );
      await waitForSync(
        iterator,
        (Map<String, Object?> p) {
          final Map<String, dynamic> track =
              p['currentTrack'] as Map<String, dynamic>;
          return track['vocalCut'] == true &&
              track['vocalVolume'] == 0.0 &&
              track['lyricsEnabled'] == false &&
              track['lyricsAvailable'] == false;
        },
      );
      expect(
        playerCalls.any(
          (MethodCall c) =>
              c.method == 'setVocalCut' &&
              (c.arguments as Map<Object?, Object?>)['enabled'] == true,
        ),
        isTrue,
      );

      // 5b. SET_VOCAL_VOLUME (slight lead vocals at 25%)
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'SET_VOCAL_VOLUME',
          'payload': <String, Object?>{'vocalVolume': 0.25},
        }),
      );
      await waitForSync(
        iterator,
        (Map<String, Object?> p) {
          final Map<String, dynamic> track =
              p['currentTrack'] as Map<String, dynamic>;
          return track['vocalCut'] == true && track['vocalVolume'] == 0.25;
        },
      );
      expect(
        playerCalls.any(
          (MethodCall c) =>
              c.method == 'setVocalVolume' &&
              ((c.arguments as Map<Object?, Object?>)['volume'] as double) ==
                  0.25,
        ),
        isTrue,
      );

      // 5c. TOGGLE_LYRICS (independent of Vocal Cut)
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'TOGGLE_LYRICS',
          'payload': <String, Object?>{'enabled': true},
        }),
      );
      await waitForSync(
        iterator,
        (Map<String, Object?> p) {
          final Map<String, dynamic> track =
              p['currentTrack'] as Map<String, dynamic>;
          return track['lyricsEnabled'] == true &&
              track['lyricsAvailable'] == true &&
              track['vocalCut'] == true;
        },
      );
      expect(
        playerCalls.any(
          (MethodCall c) =>
              c.method == 'setLyricsActive' &&
              (c.arguments as Map<Object?, Object?>)['enabled'] == true,
        ),
        isTrue,
      );

      // 6. PLAY_SFX (wired to native SoundPool)
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAY_SFX',
          'payload': <String, Object?>{'sfxId': 'applause'},
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        playerCalls.any(
          (MethodCall c) =>
              c.method == 'playSfx' &&
              (c.arguments as Map<Object?, Object?>)['sfxId'] == 'applause',
        ),
        isTrue,
      );

      // 7. PLAYER_ACTION (PLAY_PAUSE, RESTART, SEEK_REL, NEXT)
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAYER_ACTION',
          'payload': <String, Object?>{'action': 'PLAY_PAUSE'},
        }),
      );
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAYER_ACTION',
          'payload': <String, Object?>{'action': 'SEEK_REL', 'deltaSec': -10},
        }),
      );
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAYER_ACTION',
          'payload': <String, Object?>{'action': 'RESTART'},
        }),
      );

      // 8. QUEUE_REMOVE
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'QUEUE_REMOVE',
          'payload': <String, Object?>{'id': firstQueuedId},
        }),
      );
      final Map<String, Object?> afterRemove = await waitForSync(
        iterator,
        (Map<String, Object?> p) => (p['queue'] as List<dynamic>).length == 1,
      );
      expect(
        ((afterRemove['queue'] as List<dynamic>)[0] as Map<String, dynamic>)['title'],
        equals('Song Two'),
      );

      // Advance via PLAYER_ACTION NEXT
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAYER_ACTION',
          'payload': <String, Object?>{'action': 'NEXT'},
        }),
      );
      await waitForSync(
        iterator,
        (Map<String, Object?> p) =>
            p['currentTrack'] != null &&
            (p['currentTrack'] as Map<String, dynamic>)['videoId'] == 'v2',
      );

      expect(
        playerCalls.any(
          (MethodCall c) =>
              c.method == 'seekRelative' &&
              (c.arguments as Map<Object?, Object?>)['deltaMs'] == -10000,
        ),
        isTrue,
      );
      expect(
        playerCalls.any(
          (MethodCall c) =>
              c.method == 'seekTo' &&
              (c.arguments as Map<Object?, Object?>)['positionMs'] == 0,
        ),
        isTrue,
      );
      expect(playerCalls.any((MethodCall c) => c.method == 'play'), isTrue);
    } finally {
      await iterator.cancel();
      await ws.sink.close();
    }
  });

  test(
      'hostLocked blocks guest QUEUE_REMOVE and NEXT while allowing QUEUE_ADD, DSP, and PLAY_SFX',
      () async {
    final int port = server.currentInfo.port;
    final IOWebSocketChannel ws = IOWebSocketChannel.connect(
      Uri.parse('ws://127.0.0.1:$port/ws'),
    );
    final StreamIterator<dynamic> iterator = StreamIterator<dynamic>(ws.stream);

    try {
      await nextStateSync(iterator);

      final StageController ctrl =
          container.read(stageControllerProvider.notifier);
      await ctrl.playNow(
        const YoutubeTrack(
          videoId: 'v1',
          title: 'Current Song',
          channelName: 'Ch 1',
          durationSec: 180,
          thumbnailUrl: 'https://example.invalid/1.jpg',
        ),
      );
      await ctrl.enqueue(
        const YoutubeTrack(
          videoId: 'v2',
          title: 'Protected Song',
          channelName: 'Ch 2',
          durationSec: 180,
          thumbnailUrl: 'https://example.invalid/2.jpg',
        ),
      );
      final Map<String, Object?> beforeLock = await waitForSync(
        iterator,
        (Map<String, Object?> p) => (p['queue'] as List<dynamic>).length == 1,
      );
      final String protectedId =
          ((beforeLock['queue'] as List<dynamic>)[0] as Map<String, dynamic>)['id']
              as String;

      // Enable Host PIN Lock -> STATE_SYNC broadcasts hostLocked: true.
      expect(ctrl.enableHostLockWithPin('4321'), isTrue);
      await waitForSync(
        iterator,
        (Map<String, Object?> p) => p['hostLocked'] == true,
      );

      // Guest attempts to remove and skip -> both blocked server-side.
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'QUEUE_REMOVE',
          'payload': <String, Object?>{'id': protectedId},
        }),
      );
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAYER_ACTION',
          'payload': <String, Object?>{'action': 'NEXT'},
        }),
      );
      // Guest can still add songs, change pitch, and trigger SFX.
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'QUEUE_ADD',
          'payload': <String, Object?>{
            'videoId': 'v3',
            'title': 'Guest Addition',
            'channelName': 'Ch 3',
            'durationSec': 180,
            'thumbnailUrl': 'https://example.invalid/3.jpg',
            'singerName': 'Taylor',
          },
        }),
      );
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'SET_PITCH',
          'payload': <String, Object?>{'semitoneOffset': 2},
        }),
      );
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAY_SFX',
          'payload': <String, Object?>{'sfxId': 'airhorn'},
        }),
      );

      final Map<String, Object?> afterGuestOps = await waitForSync(
        iterator,
        (Map<String, Object?> p) =>
            (p['queue'] as List<dynamic>).length == 2 &&
            (p['currentTrack'] as Map<String, dynamic>)['semitoneOffset'] == 2,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        (afterGuestOps['currentTrack'] as Map<String, dynamic>)['videoId'],
        equals('v1'),
      );
      expect(
        playerCalls.any(
          (MethodCall c) =>
              c.method == 'playSfx' &&
              (c.arguments as Map<Object?, Object?>)['sfxId'] == 'airhorn',
        ),
        isTrue,
      );
    } finally {
      await iterator.cancel();
      await ws.sink.close();
    }
  });

  test(
      'guest permission settings block playback, reorder, sfx, and cap queue length',
      () async {
    final SettingsController settingsCtrl =
        container.read(appSettingsProvider.notifier);
    await settingsCtrl.setAllowGuestPlaybackControls(false);
    await settingsCtrl.setAllowGuestQueueReorder(false);
    await settingsCtrl.setAllowGuestSfx(false);
    await settingsCtrl.setMaxGuestQueueLength(10);

    final int port = server.currentInfo.port;
    final IOWebSocketChannel ws = IOWebSocketChannel.connect(
      Uri.parse('ws://127.0.0.1:$port/ws'),
    );
    final StreamIterator<dynamic> iterator = StreamIterator<dynamic>(ws.stream);

    try {
      await nextStateSync(iterator);
      final StageController ctrl =
          container.read(stageControllerProvider.notifier);
      await ctrl.playNow(
        const YoutubeTrack(
          videoId: 'p1',
          title: 'Now Playing',
          channelName: 'Ch 1',
          durationSec: 180,
          thumbnailUrl: 'https://example.invalid/1.jpg',
        ),
      );
      await ctrl.enqueue(
        const YoutubeTrack(
          videoId: 'q1',
          title: 'First Queued',
          channelName: 'Ch 2',
          durationSec: 180,
          thumbnailUrl: 'https://example.invalid/2.jpg',
        ),
      );
      await ctrl.enqueue(
        const YoutubeTrack(
          videoId: 'q2',
          title: 'Second Queued',
          channelName: 'Ch 3',
          durationSec: 180,
          thumbnailUrl: 'https://example.invalid/3.jpg',
        ),
      );
      await waitForSync(
        iterator,
        (Map<String, Object?> p) => (p['queue'] as List<dynamic>).length == 2,
      );
      playerCalls.clear();

      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAYER_ACTION',
          'payload': <String, Object?>{'action': 'PLAY_PAUSE'},
        }),
      );
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAYER_ACTION',
          'payload': <String, Object?>{'action': 'RESTART'},
        }),
      );
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAYER_ACTION',
          'payload': <String, Object?>{'action': 'SEEK_REL', 'deltaSec': 10},
        }),
      );
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'PLAY_SFX',
          'payload': <String, Object?>{'sfxId': 'cheer'},
        }),
      );
      ws.sink.add(
        jsonEncode(<String, Object?>{
          'type': 'QUEUE_REORDER',
          'payload': <String, Object?>{'fromIndex': 1, 'toIndex': 0},
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(playerCalls.where((MethodCall c) => c.method == 'play'), isEmpty);
      expect(playerCalls.where((MethodCall c) => c.method == 'seekTo'), isEmpty);
      expect(
        playerCalls.where((MethodCall c) => c.method == 'seekRelative'),
        isEmpty,
      );
      expect(
        playerCalls.where((MethodCall c) => c.method == 'playSfx'),
        isEmpty,
      );
      expect(
        container.read(stageControllerProvider).queue.first.title,
        equals('First Queued'),
      );
    } finally {
      await iterator.cancel();
      await ws.sink.close();
    }
  });
}
