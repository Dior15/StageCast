import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/core/constants.dart';
import 'package:stagecast/player/karaoke_player_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('KaraokePlaybackState', () {
    test('pitchForSemitones uses 2^(n/12)', () {
      expect(
        KaraokePlaybackState.pitchForSemitones(-6),
        closeTo(0.70710678, 1e-6),
      );
      expect(KaraokePlaybackState.pitchForSemitones(0), equals(1.0));
      expect(
        KaraokePlaybackState.pitchForSemitones(6),
        closeTo(1.41421356, 1e-6),
      );
      expect(
        KaraokePlaybackState.pitchForSemitones(12),
        closeTo(2.0, 1e-6),
      );
    });

    test('fromMap parses EventChannel payload accurately', () {
      final KaraokePlaybackState state = KaraokePlaybackState.fromMap(
        const <String, Object?>{
          'status': 'playing',
          'isPlaying': true,
          'positionMs': 42000,
          'durationMs': 185000,
          'semitones': -2,
          'pitchMultiplier': 0.8908987,
          'tempo': 0.95,
          'videoWidth': 1920,
          'videoHeight': 1080,
          'isMergedStream': true,
          'vocalCut': true,
          'vocalVolume': 0.25,
          'vocalBandGamma': 1.2,
          'lyricsActive': true,
          'avSyncOffsetMs': 50,
          'errorMessage': null,
          'errorCode': 2004,
          'isRecoverableError': true,
        },
      );

      expect(state.status, KaraokePlaybackStatus.playing);
      expect(state.isPlaying, isTrue);
      expect(state.positionMs, 42000);
      expect(state.durationMs, 185000);
      expect(state.semitones, -2);
      expect(state.pitchMultiplier, closeTo(0.8908987, 1e-6));
      expect(state.tempo, 0.95);
      expect(state.videoWidth, 1920);
      expect(state.videoHeight, 1080);
      expect(state.isMergedStream, isTrue);
      expect(state.vocalCutEnabled, isTrue);
      expect(state.vocalVolume, closeTo(0.25, 1e-6));
      expect(state.vocalBandGamma, closeTo(1.2, 1e-6));
      expect(state.lyricsActive, isTrue);
      expect(state.avSyncOffsetMs, 50);
      expect(state.errorMessage, isNull);
      expect(state.errorCode, 2004);
      expect(state.isRecoverableError, isTrue);
    });

    test('fromMap falls back to idle on unknown status', () {
      final KaraokePlaybackState state = KaraokePlaybackState.fromMap(
        const <String, Object?>{'status': 'unexpected'},
      );
      expect(state.status, KaraokePlaybackStatus.idle);
      expect(state.pitchMultiplier, 1.0);
    });
  });

  group('KaraokePlayerController', () {
    const MethodChannel methodChannel = MethodChannel('test.stagecast/player');
    const EventChannel eventChannel =
        EventChannel('test.stagecast/player_events');
    late List<MethodCall> recordedCalls;
    late StreamController<dynamic> eventController;
    late KaraokePlayerController controller;

    setUp(() {
      recordedCalls = <MethodCall>[];
      eventController = StreamController<dynamic>.broadcast();

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (MethodCall call) async {
        recordedCalls.add(call);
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
          onListen: (Object? arguments, MockStreamHandlerEventSink events) {
            eventController.stream.listen(
              events.success,
              onError: (Object error) => events.error(
                code: 'ERR',
                message: error.toString(),
              ),
            );
          },
        ),
      );

      controller = KaraokePlayerController(
        methodChannel: methodChannel,
        eventChannel: eventChannel,
      );
    });

    tearDown(() async {
      controller.dispose();
      await eventController.close();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(eventChannel, null);
    });

    test('load sends single and merged URL payloads correctly', () async {
      await controller.initialize();
      await controller.load(videoUrl: 'https://example.com/single.mp4');

      expect(recordedCalls.last.method, 'load');
      expect(recordedCalls.last.arguments, <String, Object?>{
        'videoUrl': 'https://example.com/single.mp4',
        'audioUrl': null,
        'autoPlay': true,
        'semitones': 0,
        'tempo': 1.0,
        'vocalCut': false,
        'vocalVolume': 0.0,
        'lyricsActive': false,
      });

      await controller.load(
        videoUrl: ' https://example.com/video.mp4 ',
        audioUrl: ' https://example.com/audio.mp3 ',
        autoPlay: false,
        semitones: 10,
        tempo: 0.2,
        vocalCut: true,
        vocalVolume: 0.25,
        lyricsActive: true,
      );

      expect(recordedCalls.last.arguments, <String, Object?>{
        'videoUrl': 'https://example.com/video.mp4',
        'audioUrl': 'https://example.com/audio.mp3',
        'autoPlay': false,
        'semitones': kMaxSemitones,
        'tempo': kMinTempo,
        'vocalCut': true,
        'vocalVolume': 0.25,
        'lyricsActive': true,
      });
    });

    test('setPitch clamps semitones to [-6, 6] and updates multiplier',
        () async {
      await controller.setPitch(-10);
      expect(recordedCalls.last.method, 'setPitch');
      expect(recordedCalls.last.arguments, <String, Object?>{'semitones': -6});
      expect(controller.value.semitones, -6);
      expect(controller.value.pitchMultiplier, closeTo(0.70710678, 1e-6));

      await controller.setPitch(10);
      expect(recordedCalls.last.arguments, <String, Object?>{'semitones': 6});
      expect(controller.value.semitones, 6);
      expect(controller.value.pitchMultiplier, closeTo(1.41421356, 1e-6));
    });

    test('setTempo clamps speed to [0.75, 1.25] and rounds cleanly', () async {
      await controller.setTempo(0.5);
      expect(recordedCalls.last.method, 'setTempo');
      expect(recordedCalls.last.arguments, <String, Object?>{'tempo': 0.75});
      expect(controller.value.tempo, 0.75);

      await controller.setTempo(2.0);
      expect(recordedCalls.last.arguments, <String, Object?>{'tempo': 1.25});
      expect(controller.value.tempo, 1.25);

      await controller.stepTempo(-0.05);
      expect(controller.value.tempo, 1.2);
    });

    test('setVocalCut dispatches native call and updates state', () async {
      await controller.setVocalCut(true);
      expect(recordedCalls.last.method, 'setVocalCut');
      expect(recordedCalls.last.arguments, <String, Object?>{'enabled': true});
      expect(controller.value.vocalCutEnabled, isTrue);

      await controller.setVocalCut(false);
      expect(recordedCalls.last.arguments, <String, Object?>{'enabled': false});
      expect(controller.value.vocalCutEnabled, isFalse);
    });

    test('setVocalVolume clamps to [0, 1] and setLyricsActive dispatches native call',
        () async {
      await controller.setVocalVolume(-0.4);
      expect(recordedCalls.last.method, 'setVocalVolume');
      expect(recordedCalls.last.arguments, <String, Object?>{'volume': 0.0});
      expect(controller.value.vocalVolume, 0.0);

      await controller.setVocalVolume(1.5);
      expect(recordedCalls.last.arguments, <String, Object?>{'volume': 1.0});
      expect(controller.value.vocalVolume, 1.0);

      await controller.stepVocalVolume(-0.2);
      expect(controller.value.vocalVolume, closeTo(0.8, 1e-6));

      await controller.setLyricsActive(true);
      expect(recordedCalls.last.method, 'setLyricsActive');
      expect(recordedCalls.last.arguments, <String, Object?>{'enabled': true});
      expect(controller.value.lyricsActive, isTrue);

      await controller.setLyricsActive(false);
      expect(recordedCalls.last.arguments, <String, Object?>{'enabled': false});
      expect(controller.value.lyricsActive, isFalse);
    });

    test('transport methods dispatch expected channel calls', () async {
      await controller.play();
      expect(recordedCalls.last.method, 'play');

      await controller.pause();
      expect(recordedCalls.last.method, 'pause');

      await controller.seekRelative(-10000);
      expect(recordedCalls.last.method, 'seekRelative');
      expect(
        recordedCalls.last.arguments,
        <String, Object?>{'deltaMs': -10000},
      );

      await controller.stop();
      expect(recordedCalls.last.method, 'stop');
    });

    test('load includes startPositionMs when resuming mid-stream', () async {
      await controller.initialize();
      await controller.load(
        videoUrl: 'https://example.com/resumed.mp4',
        startPositionMs: 45000,
      );

      expect(recordedCalls.last.method, 'load');
      expect(recordedCalls.last.arguments, <String, Object?>{
        'videoUrl': 'https://example.com/resumed.mp4',
        'audioUrl': null,
        'autoPlay': true,
        'semitones': 0,
        'tempo': 1.0,
        'vocalCut': false,
        'vocalVolume': 0.0,
        'lyricsActive': false,
        'startPositionMs': 45000,
      });
    });

    test('setAvSyncOffset clamps to [-250, 250] and updates state', () async {
      await controller.setAvSyncOffset(400);
      expect(recordedCalls.last.method, 'setAvSyncOffset');
      expect(recordedCalls.last.arguments, <String, Object?>{'offsetMs': 250});
      expect(controller.value.avSyncOffsetMs, 250);

      await controller.setAvSyncOffset(-400);
      expect(recordedCalls.last.arguments, <String, Object?>{'offsetMs': -250});
      expect(controller.value.avSyncOffsetMs, -250);

      await controller.stepAvSyncOffset(25);
      expect(controller.value.avSyncOffsetMs, -225);
    });

    test('setVocalBandGamma clamps to [1.0, 1.8], rounds, and updates state',
        () async {
      await controller.setVocalBandGamma(0.3);
      expect(recordedCalls.last.method, 'setVocalBandGamma');
      expect(recordedCalls.last.arguments, <String, Object?>{'gamma': 1.0});
      expect(controller.value.vocalBandGamma, 1.0);

      await controller.setVocalBandGamma(2.5);
      expect(recordedCalls.last.arguments, <String, Object?>{'gamma': 1.8});
      expect(controller.value.vocalBandGamma, 1.8);

      await controller.setVocalBandGamma(1.24);
      expect(recordedCalls.last.arguments, <String, Object?>{'gamma': 1.2});
      expect(controller.value.vocalBandGamma, 1.2);
    });

    test('playSfx validates allowed IDs and invokes native channel', () async {
      expect(await controller.playSfx('invalid_sfx'), isFalse);
      expect(
        recordedCalls.where((MethodCall c) => c.method == 'playSfx'),
        isEmpty,
      );

      expect(await controller.playSfx(' Applause '), isTrue);
      expect(recordedCalls.last.method, 'playSfx');
      expect(
        recordedCalls.last.arguments,
        <String, Object?>{'sfxId': 'applause'},
      );
    });

    test('EventChannel routes onSilenceDetected without overwriting playback state',
        () async {
      await controller.initialize();
      final List<SilenceDetectedEvent> silenceEvents = <SilenceDetectedEvent>[];
      final StreamSubscription<SilenceDetectedEvent> sub =
          controller.onSilenceDetected.listen(silenceEvents.add);
      addTearDown(sub.cancel);

      eventController.add(const <String, Object?>{
        'status': 'playing',
        'isPlaying': true,
        'positionMs': 180000,
        'durationMs': 200000,
        'semitones': 2,
        'tempo': 1.05,
      });
      await Future<void>.delayed(Duration.zero);

      eventController.add(const <String, Object?>{
        'event': 'onSilenceDetected',
        'dbfs': -52.4,
        'silentDurationMs': 4000,
        'positionMs': 184000,
        'durationMs': 200000,
      });
      await Future<void>.delayed(Duration.zero);

      expect(silenceEvents, hasLength(1));
      expect(silenceEvents.single.dbfs, closeTo(-52.4, 1e-6));
      expect(silenceEvents.single.silentDurationMs, 4000);
      expect(controller.value.status, KaraokePlaybackStatus.playing);
      expect(controller.value.positionMs, 180000);
      expect(controller.value.semitones, 2);
    });

    test('EventChannel updates controller state', () async {
      await controller.initialize();
      eventController.add(const <String, Object?>{
        'status': 'buffering',
        'isPlaying': false,
        'positionMs': 1500,
        'durationMs': 90000,
        'semitones': 3,
        'tempo': 1.1,
        'videoWidth': 1280,
        'videoHeight': 720,
        'isMergedStream': true,
      });

      await Future<void>.delayed(Duration.zero);
      expect(controller.value.status, KaraokePlaybackStatus.buffering);
      expect(controller.value.positionMs, 1500);
      expect(controller.value.semitones, 3);
      expect(controller.value.isMergedStream, isTrue);
    });
  });
}
