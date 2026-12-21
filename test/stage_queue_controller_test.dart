import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/data/youtube/stream_extractor.dart';
import 'package:stagecast/features/queue/queue_controller.dart';
import 'package:stagecast/player/karaoke_player_controller.dart';

class _FakeStreamExtractor implements StreamExtractorRepository {
  _FakeStreamExtractor();

  final Map<String, Completer<ResolvedStream>> pending =
      <String, Completer<ResolvedStream>>{};
  final List<String> resolvedIds = <String>[];

  @override
  Future<List<YoutubeTrack>> search(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
  }) async {
    return const <YoutubeTrack>[];
  }

  @override
  Future<ResolvedStream> resolveStreams(String videoId) {
    resolvedIds.add(videoId);
    final Completer<ResolvedStream>? completer = pending[videoId];
    if (completer != null) {
      return completer.future;
    }
    return Future<ResolvedStream>.value(_streamFor(videoId));
  }

  static ResolvedStream _streamFor(String videoId) {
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

YoutubeTrack _track(String id, String title) => YoutubeTrack(
      videoId: id,
      title: title,
      channelName: 'Karaoke Channel',
      durationSec: 210,
      thumbnailUrl: 'https://img.youtube.com/vi/$id/mqdefault.jpg',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel methodChannel =
      MethodChannel('test.stagecast.queue/player');
  const EventChannel eventChannel =
      EventChannel('test.stagecast.queue/player_events');

  late List<MethodCall> calls;
  late StreamController<dynamic> events;
  late _FakeStreamExtractor fakeExtractor;
  late ProviderContainer container;
  late KaraokePlayerController player;

  setUp(() async {
    calls = <MethodCall>[];
    events = StreamController<dynamic>.broadcast();
    fakeExtractor = _FakeStreamExtractor();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (MethodCall call) async {
      calls.add(call);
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
      return null;
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
      eventChannel,
      MockStreamHandler.inline(
        onListen: (Object? arguments, MockStreamHandlerEventSink sink) {
          events.stream.listen(sink.success);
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
        karaokePlayerControllerProvider.overrideWithValue(player),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    player.dispose();
    await events.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(eventChannel, null);
  });

  test('enqueue auto-plays when idle and appends when busy', () async {
    final StageController ctrl =
        container.read(stageControllerProvider.notifier);

    await ctrl.enqueue(_track('a', 'Song A'));
    StageState state = container.read(stageControllerProvider);
    expect(state.currentTrack?.videoId, 'a');
    expect(state.queue, isEmpty);
    expect(calls.where((MethodCall c) => c.method == 'load').length, 1);

    await ctrl.enqueue(_track('b', 'Song B'));
    await ctrl.enqueue(_track('c', 'Song C'));
    state = container.read(stageControllerProvider);
    expect(state.currentTrack?.videoId, 'a');
    expect(
      state.queue.map((QueueItem q) => q.videoId).toList(),
      <String>['b', 'c'],
    );
  });

  test('playNext inserts at index 0, moveQueueItem reorders, remove & clear work',
      () async {
    final StageController ctrl =
        container.read(stageControllerProvider.notifier);

    await ctrl.playNow(_track('a', 'Song A'));
    await ctrl.enqueue(_track('b', 'Song B'));
    await ctrl.enqueue(_track('c', 'Song C'));
    await ctrl.playNext(_track('d', 'Song D'));

    expect(
      container
          .read(stageControllerProvider)
          .queue
          .map((QueueItem q) => q.videoId)
          .toList(),
      <String>['d', 'b', 'c'],
    );

    ctrl.moveQueueItem(2, 0);
    expect(
      container
          .read(stageControllerProvider)
          .queue
          .map((QueueItem q) => q.videoId)
          .toList(),
      <String>['c', 'd', 'b'],
    );

    final String middleId = container.read(stageControllerProvider).queue[1].id;
    ctrl.removeFromQueue(middleId);
    expect(
      container
          .read(stageControllerProvider)
          .queue
          .map((QueueItem q) => q.videoId)
          .toList(),
      <String>['c', 'b'],
    );

    ctrl.clearQueue();
    expect(container.read(stageControllerProvider).queue, isEmpty);
  });

  test('setPitch and setTempo clamp and update currentTrack metadata', () async {
    final StageController ctrl =
        container.read(stageControllerProvider.notifier);

    await ctrl.playNow(_track('a', 'Song A'));
    await ctrl.setPitch(99);
    await ctrl.setTempo(0.2);

    final StageState state = container.read(stageControllerProvider);
    expect(state.playback.semitones, 6);
    expect(state.currentTrack?.semitoneOffset, 6);
    expect(state.playback.tempo, 0.75);
    expect(state.currentTrack?.tempoMultiplier, 0.75);

    await ctrl.resetKeyAndTempo();
    final StageState reset = container.read(stageControllerProvider);
    expect(reset.playback.semitones, 0);
    expect(reset.playback.tempo, 1.0);
  });

  test('auto-advances when native EventChannel emits ended, then returns idle',
      () async {
    final StageController ctrl =
        container.read(stageControllerProvider.notifier);

    await ctrl.playNow(_track('a', 'Song A'));
    await ctrl.enqueue(_track('b', 'Song B'));

    // First track ends -> should auto-advance to Song B.
    events.add(const <String, Object?>{
      'status': 'ended',
      'isPlaying': false,
      'positionMs': 210000,
      'durationMs': 210000,
      'semitones': 0,
      'tempo': 1.0,
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(container.read(stageControllerProvider).currentTrack?.videoId, 'b');
    expect(container.read(stageControllerProvider).queue, isEmpty);

    // Second track ends with empty queue -> returns cleanly to idle.
    events.add(const <String, Object?>{
      'status': 'ended',
      'isPlaying': false,
      'positionMs': 210000,
      'durationMs': 210000,
      'semitones': 0,
      'tempo': 1.0,
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(container.read(stageControllerProvider).isIdle, isTrue);
  });

  test('discards stale extraction when a newer track is requested', () async {
    final Completer<ResolvedStream> slowFirst = Completer<ResolvedStream>();
    fakeExtractor.pending['slow'] = slowFirst;

    final StageController ctrl =
        container.read(stageControllerProvider.notifier);

    final Future<void> firstFuture = ctrl.playNow(_track('slow', 'Slow Track'));
    final Future<void> secondFuture =
        ctrl.playNow(_track('fast', 'Fast Track'));
    await secondFuture;

    slowFirst.complete(_FakeStreamExtractor._streamFor('slow'));
    await firstFuture;

    final StageState state = container.read(stageControllerProvider);
    expect(state.currentTrack?.videoId, 'fast');

    final List<MethodCall> loadCalls =
        calls.where((MethodCall c) => c.method == 'load').toList();
    expect(loadCalls.length, 1);
    final Map<Object?, Object?> args =
        loadCalls.single.arguments as Map<Object?, Object?>;
    expect(args['videoUrl'], 'https://cdn/fast/video.mp4');
  });
}
