import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:stagecast/core/constants.dart';
import 'package:stagecast/data/youtube/stream_extractor.dart';
import 'package:stagecast/features/queue/queue_controller.dart';
import 'package:stagecast/features/stage/stage_screen.dart';
import 'package:stagecast/player/karaoke_player_controller.dart';
import 'package:stagecast/server/local_remote_server.dart';

class _FixedServerInfoNotifier extends RemoteServerInfoNotifier {
  _FixedServerInfoNotifier(this._info);

  final RemoteServerInfo _info;

  @override
  RemoteServerInfo build() => _info;
}

class _WidgetFakeExtractor implements StreamExtractorRepository {
  String? lastQuery;
  bool? lastKaraokeOnly;
  Object? resolveError;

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
        videoId: 'yt-1',
        title: 'Bohemian Rhapsody (Karaoke)',
        channelName: 'Sing King',
        durationSec: 354,
        thumbnailUrl: 'https://example.invalid/thumb1.jpg',
      ),
      YoutubeTrack(
        videoId: 'yt-2',
        title: "Don't Stop Believin' (Karaoke)",
        channelName: 'Karafun',
        durationSec: 251,
        thumbnailUrl: 'https://example.invalid/thumb2.jpg',
      ),
    ];
  }

  @override
  Future<ResolvedStream> resolveStreams(String videoId) async {
    final Object? error = resolveError;
    if (error != null) {
      throw error;
    }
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
      MethodChannel('test.stagecast.ui/player');
  const EventChannel eventChannel =
      EventChannel('test.stagecast.ui/player_events');
  const MethodChannel platformViewsChannel =
      MethodChannel('flutter/platform_views');

  late List<MethodCall> calls;
  late StreamController<dynamic> events;
  late _WidgetFakeExtractor fakeExtractor;
  late KaraokePlayerController player;

  Future<void> pumpStage(
    WidgetTester tester, {
    RemoteServerInfo? serverInfo,
  }) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          streamExtractorProvider.overrideWithValue(fakeExtractor),
          karaokePlayerControllerProvider.overrideWithValue(player),
          if (serverInfo != null)
            remoteServerInfoProvider.overrideWith(
              () => _FixedServerInfoNotifier(serverInfo),
            ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const StageScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  setUp(() async {
    calls = <MethodCall>[];
    events = StreamController<dynamic>.broadcast();
    fakeExtractor = _WidgetFakeExtractor();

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
        .setMockMethodCallHandler(platformViewsChannel, (MethodCall call) async {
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
  });

  tearDown(() async {
    player.dispose();
    await events.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platformViewsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(eventChannel, null);
  });

  testWidgets('renders Idle screen at 960x540 with zero blur/Opacity widgets',
      (WidgetTester tester) async {
    await pumpStage(tester);

    expect(find.text('StageCast TV'), findsOneWidget);
    expect(find.text('Scan with your phone to queue a song'), findsOneWidget);
    expect(find.text('Search YouTube'), findsOneWidget);
    expect(find.text('QUICK PICK KARAOKE'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);
  });

  testWidgets(
      'Search modal defaults Karaoke ON, enforces cacheWidth: 320, and plays track',
      (WidgetTester tester) async {
    await pumpStage(tester);

    await tester.tap(find.text('Search YouTube'));
    await tester.pump();

    expect(find.text('Karaoke: ON'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(fakeExtractor.lastQuery, equals('Bohemian'));
    expect(fakeExtractor.lastKaraokeOnly, isTrue);
    expect(find.text('Bohemian Rhapsody (Karaoke)'), findsOneWidget);

    // Every Image.network thumbnail must cap decoded width to 320px.
    final Iterable<Image> images =
        tester.widgetList<Image>(find.byType(Image));
    expect(images, isNotEmpty);
    for (final Image img in images) {
      final ResizeImage provider = img.image as ResizeImage;
      expect(provider.width, equals(kThumbnailCacheWidth));
    }

    // Selecting a result opens the action picker -> Play Now.
    await tester.tap(find.text('Bohemian Rhapsody (Karaoke)'));
    await tester.pump();
    expect(find.text('Play Now'), findsOneWidget);
    expect(find.text('Add to Queue'), findsOneWidget);
    expect(find.text('Play Next'), findsOneWidget);

    await tester.tap(find.text('Play Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(calls.any((MethodCall c) => c.method == 'load'), isTrue);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);
  });

  testWidgets('HUD auto-hides after 5s and remote keymap controls pitch/seek/drawer/back',
      (WidgetTester tester) async {
    await pumpStage(tester);

    // Start playback via Quick Pick -> Search -> Play Now.
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.tap(find.text('Bohemian Rhapsody (Karaoke)'));
    await tester.pump();
    await tester.tap(find.text('Play Now'));
    await tester.pump();

    // Simulate active playback from native ExoPlayer within the FakeAsync zone.
    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 15000,
      durationMs: 354000,
      semitones: 0,
      pitchMultiplier: 1.0,
      tempo: 1.0,
      videoWidth: 1920,
      videoHeight: 1080,
      isMergedStream: true,
    );
    await tester.pump();

    expect(player.value.isPlaying, isTrue);
    expect(find.text('Hide HUD'), findsOneWidget);

    // Wait 5 seconds -> HUD auto-hides and compact corner badge appears.
    await tester.pump(kHudAutoHideDuration);
    await tester.pump();
    expect(find.text('Hide HUD'), findsNothing);
    expect(find.textContaining('OK: HUD'), findsOneWidget);

    // Verify no Opacity/BackdropFilter over live video even with corner badge.
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);

    // DPAD_UP steps key +1 with instant center toast.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(find.text('Key: +1 st'), findsOneWidget);

    // DPAD_LEFT seeks -10s.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(find.text('Seek -10s'), findsOneWidget);
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'seekRelative' &&
            (c.arguments as Map<Object?, Object?>)['deltaMs'] == -10000,
      ),
      isTrue,
    );

    // MENU opens the 380dp Side Drawer with 3 tabs.
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    expect(find.text('Stage Controls'), findsOneWidget);
    expect(find.text('Key & Tempo'), findsOneWidget);
    expect(find.text('Audio'), findsOneWidget);

    // Switch to Audio tab.
    await tester.tap(find.text('Audio'));
    await tester.pump();
    expect(find.text('STREAM TELEMETRY'), findsOneWidget);
    expect(find.text('MERGED V+A'), findsOneWidget);

    // First BACK closes drawer.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Stage Controls'), findsNothing);

    // DPAD_CENTER reveals HUD.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(find.text('Hide HUD'), findsOneWidget);

    // BACK hides HUD.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Hide HUD'), findsNothing);

    // Next BACK prompts double-press to exit.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Press BACK again to exit'), findsOneWidget);

    // Flush pending timers cleanly.
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'error overlay and bottom HUD isolate horizontal/vertical D-pad traversal',
      (WidgetTester tester) async {
    fakeExtractor.resolveError = ArgumentError('No host specified in URI');
    await pumpStage(tester);

    String focusedLabel() {
      final FocusNode? primary = FocusManager.instance.primaryFocus;
      if (primary == null) return '<null>';
      String label = primary.debugLabel ?? primary.toStringShort();
      final BuildContext? ctx = primary.context;
      if (ctx != null) {
        void visit(Element e) {
          if (e.widget is Text && label == (primary.debugLabel ?? primary.toStringShort())) {
            label = (e.widget as Text).data ?? label;
            return;
          }
          e.visitChildren(visit);
        }

        (ctx as Element).visitChildren(visit);
      }
      return label;
    }

    // Trigger playback that fails with "No host specified in URI".
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.tap(find.text('Bohemian Rhapsody (Karaoke)'));
    await tester.pump();
    await tester.tap(find.text('Play Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.textContaining('No host specified'), findsNothing);
    expect(
      find.text('Could not load this song. Please try again.'),
      findsOneWidget,
    );
    expect(focusedLabel(), equals('Retry'));

    // Horizontal traversal inside error overlay moves strictly Retry <-> Back to Stage.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('Back to Stage'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('Back to Stage'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(focusedLabel(), equals('Retry'));

    // Vertical traversal: Retry -> UP -> Search -> DOWN -> Retry -> DOWN -> Play.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focusedLabel(), equals('Search'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedLabel(), equals('Retry'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedLabel(), equals('Play'));

    // Transport row RIGHT stays in row (Restart -> Stage, never Retry).
    for (int i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(focusedLabel(), equals('Restart'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('Stage'));

    // Key/Tempo row RIGHT stays in row (+1 -> -0.05x, never Retry).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // Restart
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // +1
    await tester.pump();
    expect(focusedLabel(), equals('+1'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // -0.05x
    await tester.pump();
    expect(focusedLabel(), equals('-0.05x'));

    // Flush pending timers cleanly.
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'displays live LAN QR on idle and toggleable corner QR badge during playback',
      (WidgetTester tester) async {
    const RemoteServerInfo info = RemoteServerInfo(
      isRunning: true,
      lanIp: '192.168.1.42',
      port: 8080,
      connectedClients: 2,
    );
    await pumpStage(tester, serverInfo: info);

    expect(find.text('http://192.168.1.42:8080'), findsOneWidget);
    expect(find.text('2 phones connected'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);

    // Start playback.
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.tap(find.text('Bohemian Rhapsody (Karaoke)'));
    await tester.pump();
    await tester.tap(find.text('Play Now'));
    await tester.pump();

    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 12000,
      durationMs: 354000,
      semitones: 0,
      pitchMultiplier: 1.0,
      tempo: 1.0,
      videoWidth: 1920,
      videoHeight: 1080,
      isMergedStream: true,
    );
    await tester.pump();

    // Auto-hide HUD -> top-right QR badge appears with zero Opacity/blur.
    await tester.pump(kHudAutoHideDuration);
    await tester.pump();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('http://192.168.1.42:8080'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);

    // Reveal HUD -> toggle QR badge OFF -> auto-hide hides corner QR badge.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(find.text('QR: ON'), findsOneWidget);
    await tester.tap(find.text('QR: ON'));
    await tester.pump();
    expect(find.text('QR: OFF'), findsOneWidget);

    await tester.pump(kHudAutoHideDuration);
    await tester.pump();
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('http://192.168.1.42:8080'), findsNothing);

    await tester.pump(const Duration(seconds: 6));
  });
}
