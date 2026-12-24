import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:stagecast/core/constants.dart';
import 'package:stagecast/core/tv_focus_button.dart';
import 'package:stagecast/core/tv_focus_card.dart';
import 'package:stagecast/core/tv_keycap_hint.dart';
import 'package:stagecast/data/db/app_database.dart';
import 'package:stagecast/data/lyrics/lrclib_client.dart';
import 'package:stagecast/data/lyrics/youtube_captions.dart';
import 'package:stagecast/data/youtube/stream_extractor.dart';
import 'package:stagecast/features/queue/queue_controller.dart';
import 'package:stagecast/features/queue/stage_drawer.dart';
import 'package:stagecast/features/search/tv_search_modal.dart';
import 'package:stagecast/features/settings/app_settings.dart';
import 'package:stagecast/features/settings/settings_controller.dart';
import 'package:stagecast/features/settings/settings_modal.dart';
import 'package:stagecast/features/settings/settings_storage.dart';
import 'package:stagecast/features/stage/home_feed_controller.dart';
import 'package:stagecast/features/stage/home_video_shelf.dart';
import 'package:stagecast/features/stage/lyrics_overlay.dart';
import 'package:stagecast/features/stage/stage_screen.dart';
import 'package:stagecast/features/stage/transition_banner.dart';
import 'package:stagecast/player/karaoke_player_controller.dart';
import 'package:stagecast/player/karaoke_video_surface.dart';
import 'package:stagecast/server/local_remote_server.dart';

class _WidgetFakeLyricsRepository implements LyricsRepository {
  @override
  Future<SyncedLyrics?> fetchSyncedLyrics({
    required String videoId,
    required String title,
    String channelName = '',
    int durationSec = 0,
  }) async {
    return const SyncedLyrics(
      trackName: 'Bohemian Rhapsody',
      artistName: 'Queen',
      lines: <LyricLine>[
        LyricLine(timestampMs: 0, text: 'Is this the real life?'),
        LyricLine(timestampMs: 100, text: 'Is this just fantasy?'),
        LyricLine(timestampMs: 250, text: 'Caught in a landslide'),
      ],
    );
  }
}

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
  List<YoutubeTrack>? karaokePage2;
  List<YoutubeTrack>? songsPage2;
  Object? karaokeLoadMoreError;
  Object? songsLoadMoreError;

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
      if (pageToken == 'hk-page-2') {
        final Object? error = karaokeLoadMoreError;
        if (error != null) throw error;
        return YoutubeSearchPage(
          tracks: karaokePage2 ?? const <YoutubeTrack>[],
        );
      }
      final bool hasMore =
          karaokePage2 != null || karaokeLoadMoreError != null;
      return YoutubeSearchPage(
        tracks: const <YoutubeTrack>[
          YoutubeTrack(
            videoId: 'hk-1',
            title: 'Sweet Caroline (Karaoke)',
            channelName: 'Sing King',
            durationSec: 205,
            thumbnailUrl: 'https://example.invalid/hk1.jpg',
          ),
          YoutubeTrack(
            videoId: 'hk-2',
            title: 'Mr. Brightside (Karaoke)',
            channelName: 'Karafun',
            durationSec: 222,
            thumbnailUrl: 'https://example.invalid/hk2.jpg',
          ),
        ],
        nextPageToken: hasMore ? 'hk-page-2' : null,
      );
    }
    if (query == kHomeSongsQuery) {
      if (pageToken == 'hs-page-2') {
        final Object? error = songsLoadMoreError;
        if (error != null) throw error;
        return YoutubeSearchPage(
          tracks: songsPage2 ?? const <YoutubeTrack>[],
        );
      }
      final bool hasMore = songsPage2 != null || songsLoadMoreError != null;
      return YoutubeSearchPage(
        tracks: const <YoutubeTrack>[
          YoutubeTrack(
            videoId: 'hs-1',
            title: 'Blinding Lights - The Weeknd',
            channelName: 'The Weeknd',
            durationSec: 200,
            thumbnailUrl: 'https://example.invalid/hs1.jpg',
          ),
          YoutubeTrack(
            videoId: 'hs-2',
            title: 'Shallow - Lady Gaga',
            channelName: 'Lady Gaga',
            durationSec: 216,
            thumbnailUrl: 'https://example.invalid/hs2.jpg',
          ),
        ],
        nextPageToken: hasMore ? 'hs-page-2' : null,
      );
    }
    lastQuery = query;
    lastKaraokeOnly = karaokeOnly;
    return const YoutubeSearchPage(
      tracks: <YoutubeTrack>[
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
      ],
    );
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
  late AppDatabase testDb;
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
          lyricsRepositoryProvider
              .overrideWithValue(_WidgetFakeLyricsRepository()),
          appDatabaseProvider.overrideWithValue(testDb),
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
    testDb = AppDatabase.forTesting(NativeDatabase.memory());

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
    await testDb.close();
    player.dispose();
    await events.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platformViewsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(eventChannel, null);
  });

  testWidgets('renders Idle screen at 960x540 with 3 video shelves and zero blur/Opacity widgets',
      (WidgetTester tester) async {
    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('StageCast TV'), findsOneWidget);
    expect(find.text('Scan with your phone to queue a song'), findsOneWidget);
    expect(find.text('Search YouTube'), findsOneWidget);
    expect(find.text('KARAOKE SUGGESTIONS'), findsOneWidget);
    expect(find.text('SONGS'), findsOneWidget);
    expect(find.text('RECENT PLAYS'), findsOneWidget);
    expect(find.text('Sweet Caroline (Karaoke)'), findsOneWidget);
    expect(find.text('Blinding Lights - The Weeknd'), findsOneWidget);

    // Every rendered Image.network thumbnail must cap decoded width to 320px.
    final Iterable<Image> images =
        tester.widgetList<Image>(find.byType(Image));
    expect(images, isNotEmpty);
    for (final Image img in images) {
      final ResizeImage provider = img.image as ResizeImage;
      expect(provider.width, equals(kThumbnailCacheWidth));
    }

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

  testWidgets('HUD auto-hides after 3s and remote keymap controls pitch/seek/drawer/back',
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
    expect(find.text('Pause'), findsOneWidget);
    expect(find.text('Hide HUD'), findsNothing);

    // Wait 3 seconds -> HUD auto-hides and compact corner badge appears.
    expect(kHudAutoHideDuration, equals(const Duration(seconds: 3)));
    await tester.pump(kHudAutoHideDuration);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Pause'), findsNothing);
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
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Stage Controls'), findsOneWidget);
    expect(find.text('Key & Tempo'), findsOneWidget);
    expect(find.text('Audio & Sync'), findsOneWidget);

    // Switch to Audio & Sync tab -> user-first order, collapsible telemetry.
    await tester.tap(find.text('Audio & Sync'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('PARTY SOUNDBOARD'), findsOneWidget);
    expect(find.text('A/V SYNC OFFSET'), findsOneWidget);
    expect(find.text('HOST PIN LOCK'), findsOneWidget);
    expect(find.text('STREAM TELEMETRY'), findsNothing);

    await tester.ensureVisible(find.text('Applause'));
    await tester.tap(find.text('Applause'));
    await tester.pump();
    expect(find.text('SFX: Applause'), findsOneWidget);
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'playSfx' &&
            (c.arguments as Map<Object?, Object?>)['sfxId'] == 'applause',
      ),
      isTrue,
    );

    await tester.ensureVisible(find.text('Stream Diagnostics'));
    await tester.tap(find.text('Stream Diagnostics'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('STREAM TELEMETRY'), findsOneWidget);
    expect(find.text('MERGED V+A'), findsWidgets);

    // First BACK closes drawer.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Stage Controls'), findsNothing);

    // DPAD_CENTER reveals HUD.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Pause'), findsOneWidget);

    // BACK hides HUD.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Pause'), findsNothing);

    // Next BACK returns to Search modal with cursor on the played video (no exit prompt).
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(TvSearchModal), findsOneWidget);
    expect(find.text('Press BACK again to exit'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchFirstResult'),
    );

    // Next BACK closes Search back to idle Home (no exit prompt).
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(TvSearchModal), findsNothing);
    expect(find.text('Press BACK again to exit'), findsNothing);

    // Next BACK on idle Home prompts double-press to exit.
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

    // Transport row RIGHT stays in row (Play -> +10s -> Stage, never Retry).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('+10s'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('Stage'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('Stage'));

    // Move left to Play, then DOWN into compact Stage row.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // +10s
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // Play
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // Stage row
    await tester.pump();
    // Move to the leftmost pill (Key) regardless of which column was nearest.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();

    // OK toggles Adjust Mode -> RIGHT steps +1 st, DOWN resets to 0 st, OK exits.
    await tester.sendKeyEvent(LogicalKeyboardKey.select); // Enter adjust mode
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // +1 st
    await tester.pump();
    await tester.pump();
    expect(player.value.semitones, equals(1));
    expect(find.text('+1 st'), findsOneWidget);
    expect(find.text('KEY +1 st'), findsNothing);
    expect(find.text('Key: +1 st'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // Reset to 0 st
    await tester.pump();
    await tester.pump();
    expect(player.value.semitones, equals(0));
    expect(find.text('0 st'), findsOneWidget);
    expect(find.text('KEY 0 st'), findsNothing);
    expect(find.text('Key: 0 st'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.select); // Exit adjust mode
    await tester.pump();

    // In browse mode again, RIGHT x2 moves from Key -> Tempo -> Vocals -> Lyrics: OFF.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // Tempo
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // Vocals
    await tester.pump();
    expect(focusedLabel(), equals('Vocals'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // Lyrics: OFF
    await tester.pump();
    expect(focusedLabel(), equals('Lyrics: OFF'));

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

  testWidgets(
      'hides QR controls/badge when web server is off and removes all HUD top-bar pills',
      (WidgetTester tester) async {
    const RemoteServerInfo info = RemoteServerInfo(
      isRunning: true,
      lanIp: '192.168.1.42',
      port: 8080,
      connectedClients: 0,
    );
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final MemorySettingsStorage storage = MemorySettingsStorage();
    await storage.save(
      const AppSettings(
        remoteServerEnabled: false,
        showCornerQrBadge: true,
      ).toJson(),
    );

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(fakeExtractor),
        lyricsRepositoryProvider
            .overrideWithValue(_WidgetFakeLyricsRepository()),
        appDatabaseProvider.overrideWithValue(testDb),
        karaokePlayerControllerProvider.overrideWithValue(player),
        settingsStorageProvider.overrideWithValue(storage),
        localRemoteServerProvider.overrideWith(
          (Ref ref) => _NoopLocalRemoteServer(
            extractor: fakeExtractor,
            stageController: ref.read(stageControllerProvider.notifier),
            readStageState: () => ref.read(stageControllerProvider),
          ),
        ),
        remoteServerInfoProvider.overrideWith(
          () => _FixedServerInfoNotifier(info),
        ),
      ],
    );
    addTearDown(container.dispose);

    await container.read(appSettingsProvider.notifier).hydrate();
    await container
        .read(stageControllerProvider.notifier)
        .applySavedSettings(container.read(appSettingsProvider));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const StageScreen(),
        ),
      ),
    );
    await tester.pump();

    final StageController stageController =
        container.read(stageControllerProvider.notifier);
    await stageController.playNow(
      const YoutubeTrack(
        videoId: 'yt-1',
        title: 'Bohemian Rhapsody (Karaoke)',
        channelName: 'Sing King',
        durationSec: 354,
        thumbnailUrl: 'https://example.invalid/thumb1.jpg',
      ),
    );
    await stageController.setPitch(1);
    await stageController.setTempo(1.10);
    await stageController.setVocalCut(true);
    await stageController.setLyricsEnabled(true);
    player.value = player.value.copyWith(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 12000,
      durationMs: 354000,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final Finder topBar =
        find.byKey(const ValueKey<String>('playback_hud_top_bar'));
    expect(topBar, findsOneWidget);

    // QR toggle hidden when remote server is off.
    expect(find.text('QR: ON'), findsNothing);
    expect(find.text('QR: OFF'), findsNothing);

    // All status pills removed from the HUD top bar even when active.
    expect(
      find.descendant(of: topBar, matching: find.text('KEY +1 st')),
      findsNothing,
    );
    expect(
      find.descendant(of: topBar, matching: find.text('1.10x')),
      findsNothing,
    );
    expect(
      find.descendant(of: topBar, matching: find.text('VOCAL CUT')),
      findsNothing,
    );
    expect(
      find.descendant(of: topBar, matching: find.text('LYRICS')),
      findsNothing,
    );

    // D-pad top row traversal moves cleanly between Minimize and Search.
    String? focusedText() {
      final BuildContext? ctx = FocusManager.instance.primaryFocus?.context;
      if (ctx == null) return null;
      final Finder textFinder = find.descendant(
        of: find.byWidget(ctx.widget),
        matching: find.byType(Text),
      );
      if (textFinder.evaluate().isEmpty) return null;
      return tester.widget<Text>(textFinder.first).data;
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp); // Transport -> Top
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // -> Search
    await tester.pump();
    expect(focusedText(), equals('Search'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight); // Stays at Search
    await tester.pump();
    expect(focusedText(), equals('Search'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft); // -> Minimize
    await tester.pump();
    expect(focusedText(), equals('Minimize'));

    // Auto-hide HUD -> corner QR badge stays hidden while server is off.
    await tester.pump(kHudAutoHideDuration);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('OK: HUD'), findsNothing);

    // Drawer Audio & Sync tab omits Corner QR Badge toggle when server is off.
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Audio & Sync'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('Corner QR Badge:'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // Re-enabling remote server restores HUD QR button and corner QR badge.
    await container
        .read(appSettingsProvider.notifier)
        .setRemoteServerEnabled(true);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('QR: ON'), findsOneWidget);

    await tester.pump(kHudAutoHideDuration);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(QrImageView), findsOneWidget);

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);

    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'removes Idle Phone Remote hero when web server is off and restores it when re-enabled',
      (WidgetTester tester) async {
    const RemoteServerInfo info = RemoteServerInfo(
      isRunning: true,
      lanIp: '192.168.1.42',
      port: 8080,
      connectedClients: 0,
    );
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final MemorySettingsStorage storage = MemorySettingsStorage();
    await storage.save(
      const AppSettings(
        remoteServerEnabled: false,
      ).toJson(),
    );

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(fakeExtractor),
        lyricsRepositoryProvider
            .overrideWithValue(_WidgetFakeLyricsRepository()),
        appDatabaseProvider.overrideWithValue(testDb),
        karaokePlayerControllerProvider.overrideWithValue(player),
        settingsStorageProvider.overrideWithValue(storage),
        localRemoteServerProvider.overrideWith(
          (Ref ref) => _NoopLocalRemoteServer(
            extractor: fakeExtractor,
            stageController: ref.read(stageControllerProvider.notifier),
            readStageState: () => ref.read(stageControllerProvider),
          ),
        ),
        remoteServerInfoProvider.overrideWith(
          () => _FixedServerInfoNotifier(info),
        ),
      ],
    );
    addTearDown(container.dispose);

    await container.read(appSettingsProvider.notifier).hydrate();
    await container
        .read(stageControllerProvider.notifier)
        .applySavedSettings(container.read(appSettingsProvider));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const StageScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Hero card and all Phone Remote / Solo TV copy are completely absent.
    expect(
      find.byKey(const ValueKey<String>('idle_phone_remote_hero')),
      findsNothing,
    );
    expect(find.text('GUEST PHONE REMOTE'), findsNothing);
    expect(find.text('SOLO TV MODE'), findsNothing);
    expect(find.text('Phone Remote Off'), findsNothing);
    expect(find.text('Scan with your phone to queue a song'), findsNothing);
    expect(find.byType(QrImageView), findsNothing);

    // Shelves render directly below the header bar.
    expect(find.text('KARAOKE SUGGESTIONS'), findsOneWidget);
    expect(find.text('SONGS'), findsOneWidget);
    final double offTopY =
        tester.getTopLeft(find.text('KARAOKE SUGGESTIONS')).dy;

    // D-pad vertical navigation works cleanly without the hero.
    String? focusedDebugLabel() => FocusManager.instance.primaryFocus?.debugLabel;
    expect(focusedDebugLabel(), equals('IdleSearchBtn'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedDebugLabel(), equals('IdleKaraoke0'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(focusedDebugLabel(), equals('IdleSong0'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(focusedDebugLabel(), equals('IdleKaraoke0'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(focusedDebugLabel(), equals('IdleSearchBtn'));

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);

    // Re-enabling the server restores the hero card and pushes shelves down.
    await container
        .read(appSettingsProvider.notifier)
        .setRemoteServerEnabled(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.byKey(const ValueKey<String>('idle_phone_remote_hero')),
      findsOneWidget,
    );
    expect(find.text('Scan with your phone to queue a song'), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    final double onTopY =
        tester.getTopLeft(find.text('KARAOKE SUGGESTIONS')).dy;
    expect(onTopY, greaterThan(offTopY));

    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'LyricsOverlay renders #B3000000 bar, 36sp/24sp lines, syncs cleanly, and uses zero blur/Opacity',
      (WidgetTester tester) async {
    await pumpStage(tester);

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
      positionMs: 0,
      durationMs: 354000,
      semitones: 0,
      pitchMultiplier: 1.0,
      tempo: 1.0,
      videoWidth: 1920,
      videoHeight: 1080,
      isMergedStream: true,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(LyricsOverlay), findsNothing);
    expect(find.text('Lyrics: OFF'), findsOneWidget);
    expect(find.text('Vocals'), findsOneWidget);

    // Toggle Lyrics ON independently from the bottom HUD row (Vocal Cut stays OFF).
    await tester.tap(find.text('Lyrics: OFF'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(LyricsOverlay), findsOneWidget);
    expect(find.text('LYRICS'), findsNothing);
    expect(find.text('Lyrics: ON'), findsOneWidget);
    expect(find.text('VOCAL CUT'), findsNothing);
    expect(find.text('Is this the real life?'), findsOneWidget);
    expect(find.text('Is this just fantasy?'), findsOneWidget);

    final Text activeText =
        tester.widget<Text>(find.text('Is this the real life?'));
    final Text nextText =
        tester.widget<Text>(find.text('Is this just fantasy?'));
    expect(activeText.style?.fontSize, equals(36));
    expect(nextText.style?.fontSize, equals(24));

    final Container overlayContainer = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(LyricsOverlay),
            matching: find.byType(Container),
          )
          .first,
    );
    final BoxDecoration decoration =
        overlayContainer.decoration! as BoxDecoration;
    expect(decoration.color, equals(const Color(0xB3000000)));

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);

    // Advance playback position past 100 ms -> active/next lines update.
    player.value = player.value.copyWith(positionMs: 120);
    await tester.pump();
    expect(find.text('Is this just fantasy?'), findsOneWidget);
    expect(find.text('Caught in a landslide'), findsOneWidget);

    // Open Drawer Audio & Sync tab: toggle Vocal Cut ON + adjust volume, then turn Lyrics OFF.
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Audio & Sync'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Synced lyrics loaded'), findsOneWidget);

    // Enable Vocal Cut (0%) and raise lead vocal volume to 20%.
    await tester.ensureVisible(find.text('Vocal Cut: OFF'));
    await tester.tap(find.text('Vocal Cut: OFF'));
    await tester.pump();
    expect(find.text('0% CUT'), findsOneWidget);

    await tester.ensureVisible(find.text('+10%'));
    await tester.tap(find.text('+10%'));
    await tester.pump();
    await tester.tap(find.text('+10%'));
    await tester.pump();
    expect(find.text('VOCALS 20%'), findsWidgets);
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'setVocalVolume' &&
            ((c.arguments as Map<Object?, Object?>)['volume'] as double) == 0.2,
      ),
      isTrue,
    );
    // Lyrics remain mounted while adjusting Vocal Cut.
    expect(find.byType(LyricsOverlay), findsOneWidget);

    // Toggle Lyrics Display OFF independently.
    await tester.ensureVisible(find.text('Lyrics Display: ON'));
    await tester.tap(find.text('Lyrics Display: ON'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(LyricsOverlay), findsNothing);
    // Vocal Cut stays ON at 20%.
    expect(find.text('VOCALS 20%'), findsWidgets);

    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'Audio & Sync drawer controls A/V sync offset and 4-digit Host PIN lock',
      (WidgetTester tester) async {
    await pumpStage(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Audio & Sync'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // A/V Sync Offset stepper (+25 ms).
    await tester.ensureVisible(find.text('+25 ms'));
    await tester.tap(find.text('+25 ms'));
    await tester.pump();
    expect(find.text('+25 ms'), findsWidgets);
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'setAvSyncOffset' &&
            (c.arguments as Map<Object?, Object?>)['offsetMs'] == 25,
      ),
      isTrue,
    );

    // Set 4-digit Host PIN & Lock.
    await tester.ensureVisible(find.text('Set 4-Digit PIN & Lock'));
    await tester.tap(find.text('Set 4-Digit PIN & Lock'));
    await tester.pump();
    for (final String d in <String>['1', '2', '3', '4']) {
      await tester.ensureVisible(find.text(d));
      await tester.tap(find.text(d));
      await tester.pump();
    }
    await tester.ensureVisible(find.text('Lock'));
    await tester.tap(find.text('Lock'));
    await tester.pump();
    expect(find.text('LOCKED (PIN)'), findsOneWidget);
    expect(find.text('Unlock (Enter PIN)'), findsOneWidget);

    // Unlock with wrong PIN fails, then correct PIN unlocks.
    await tester.ensureVisible(find.text('Unlock (Enter PIN)'));
    await tester.tap(find.text('Unlock (Enter PIN)'));
    await tester.pump();
    for (final String d in <String>['9', '9', '9', '9']) {
      await tester.ensureVisible(find.text(d));
      await tester.tap(find.text(d));
      await tester.pump();
    }
    await tester.ensureVisible(find.text('Unlock'));
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    expect(find.text('Incorrect PIN'), findsOneWidget);

    for (final String d in <String>['1', '2', '3', '4']) {
      await tester.ensureVisible(find.text(d));
      await tester.tap(find.text(d));
      await tester.pump();
    }
    await tester.ensureVisible(find.text('Unlock'));
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    expect(find.text('UNLOCKED'), findsOneWidget);

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'Side drawer Queue tab uses 1-stop cards that open action menu dialog',
      (WidgetTester tester) async {
    await pumpStage(tester);

    // Enqueue two songs so the second sits in UP NEXT.
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.tap(find.text('Bohemian Rhapsody (Karaoke)'));
    await tester.pump();
    await tester.tap(find.text('Play Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.enterText(find.byType(TextField), 'Journey');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.tap(find.text("Don't Stop Believin' (Karaoke)"));
    await tester.pump();
    await tester.tap(find.text('Add to Queue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // Open drawer -> Queue tab shows 1-stop card without inline Up/Down/Del buttons.
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Move Up'), findsNothing);
    expect(find.text('Remove from Queue'), findsNothing);

    // Tapping queued card opens vertical TV action dialog.
    await tester.tap(find.text("Don't Stop Believin' (Karaoke)"));
    await tester.pump();
    expect(find.text('Play Now'), findsOneWidget);
    expect(find.text('Move Up'), findsOneWidget);
    expect(find.text('Move Down'), findsOneWidget);
    expect(find.text('Remove from Queue'), findsOneWidget);

    await tester.tap(find.text('Remove from Queue'));
    await tester.pump();
    expect(find.text('Removed from queue'), findsNothing);
    expect(find.text('Queue (0)'), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'TransitionBanner renders UP NEXT copy with countdown and zero blur/Opacity',
      (WidgetTester tester) async {
    await pumpStage(tester);

    // Start playback and enqueue a second song.
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.tap(find.text('Bohemian Rhapsody (Karaoke)'));
    await tester.pump();
    await tester.tap(find.text('Play Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.enterText(find.byType(TextField), 'Journey');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.tap(find.text("Don't Stop Believin' (Karaoke)"));
    await tester.pump();
    await tester.tap(find.text('Add to Queue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    // Close search modal so playback stage & TransitionBanner are visible.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 175000,
      durationMs: 200000,
      semitones: 0,
      pitchMultiplier: 1.0,
      tempo: 1.0,
      videoWidth: 1920,
      videoHeight: 1080,
      isMergedStream: true,
    );
    await tester.pump();

    events.add(const <String, Object?>{
      'event': 'onSilenceDetected',
      'dbfs': -52.0,
      'silentDurationMs': 4000,
      'positionMs': 179000,
      'durationMs': 200000,
    });
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();

    expect(find.byType(TransitionBanner), findsOneWidget);
    expect(
      find.text("UP NEXT: Host — Don't Stop Believin' (Karaoke) | Key: 0"),
      findsOneWidget,
    );
    expect(find.text('5s'), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);

    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'LyricsOverlay supports sweep, word highlight, 3-dot countdown, and word-synced drawer status',
      (WidgetTester tester) async {
    const SyncedLyrics wordLyrics = SyncedLyrics(
      trackName: 'Word Song',
      artistName: 'Test Artist',
      lines: <LyricLine>[
        LyricLine(
          timestampMs: 4000,
          endTimestampMs: 6500,
          text: 'Sing along now',
          words: <LyricWord>[
            LyricWord(text: 'Sing ', startMs: 4000, endMs: 4800),
            LyricWord(text: 'along ', startMs: 4800, endMs: 5600),
            LyricWord(text: 'now', startMs: 5600, endMs: 6500),
          ],
        ),
      ],
    );

    Widget buildHarness(int positionMs, LyricsHighlightMode mode) {
      return MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: Stack(
            children: <Widget>[
              LyricsOverlay(
                lyrics: wordLyrics,
                isLoading: false,
                positionMs: positionMs,
                isPlaying: false,
                tempo: 1.0,
                hudVisible: false,
                highlightMode: mode,
              ),
            ],
          ),
        ),
      );
    }

    // 3-dot countdown at 2500ms before line (msUntilNext = 1500ms -> 2 lit dots).
    await tester.pumpWidget(buildHarness(2500, LyricsHighlightMode.sweep));
    expect(find.text('Sing along now'), findsOneWidget); // next line preview
    final List<Container> dotContainers = tester
        .widgetList<Container>(
          find.descendant(
            of: find.byType(LyricsOverlay),
            matching: find.byType(Container),
          ),
        )
        .where((Container c) {
          final Decoration? d = c.decoration;
          return d is BoxDecoration && d.shape == BoxShape.circle;
        })
        .toList();
    expect(dotContainers.length, equals(3));
    expect(
      (dotContainers[0].decoration! as BoxDecoration).color,
      equals(kLyricsActiveColor),
    );
    expect(
      (dotContainers[1].decoration! as BoxDecoration).color,
      equals(kLyricsActiveColor),
    );
    expect(
      (dotContainers[2].decoration! as BoxDecoration).color,
      isNot(equals(kLyricsActiveColor)),
    );

    // Sweep mode renders CustomPaint inside RepaintBoundary with zero blur/Opacity.
    await tester.pumpWidget(buildHarness(4900, LyricsHighlightMode.sweep));
    expect(
      find.descendant(
        of: find.byType(LyricsOverlay),
        matching: find.byType(CustomPaint),
      ),
      findsWidgets,
    );
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);

    // Word mode colors started words with activeColor and upcoming with unsungColor.
    await tester.pumpWidget(buildHarness(5000, LyricsHighlightMode.word));
    final Text richWord = tester.widget<Text>(
      find
          .descendant(
            of: find.byType(LyricsOverlay),
            matching: find.byType(Text),
          )
          .first,
    );
    final TextSpan rootSpan = richWord.textSpan! as TextSpan;
    final List<InlineSpan> spans = rootSpan.children!;
    expect(spans.length, equals(3));
    expect((spans[0] as TextSpan).style?.color, equals(kLyricsActiveColor));
    expect((spans[1] as TextSpan).style?.color, equals(kLyricsActiveColor));
    expect((spans[2] as TextSpan).style?.color, equals(kLyricsUnsungColor));

    // Drawer displays "Word-synced lyrics loaded" for word-synced lyrics.
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          streamExtractorProvider.overrideWithValue(fakeExtractor),
          lyricsRepositoryProvider.overrideWithValue(
            _FixedWordSyncedLyricsRepository(wordLyrics),
          ),
          appDatabaseProvider.overrideWithValue(testDb),
          karaokePlayerControllerProvider.overrideWithValue(player),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const StageScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Word');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.tap(find.text('Bohemian Rhapsody (Karaoke)'));
    await tester.pump();
    await tester.tap(find.text('Play Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Lyrics: OFF'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Audio & Sync'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.ensureVisible(find.text('Word-synced lyrics loaded'));
    expect(find.text('Word-synced lyrics loaded'), findsOneWidget);
  });

  testWidgets(
      'idle header right-justifies buttons, Karaoke shelf scales unclipped, and TvFocusCard has no top accent bar',
      (WidgetTester tester) async {
    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    // 1. Settings button right edge aligns with the hero card and overscan edge.
    final Finder settingsBtn = find.ancestor(
      of: find.byIcon(Icons.settings_rounded),
      matching: find.byType(TvFocusButton),
    );
    final Rect settingsRect = tester.getRect(settingsBtn);
    final Finder heroCard = find
        .ancestor(
          of: find.text('Scan with your phone to queue a song'),
          matching: find.byType(Container),
        )
        .first;
    final Rect heroRect = tester.getRect(heroCard);
    expect(
      (settingsRect.right - heroRect.right).abs(),
      lessThanOrEqualTo(2.0),
    );
    expect(
      (settingsRect.right - (960.0 - kOverscanHorizontal)).abs(),
      lessThanOrEqualTo(2.0),
    );

    // 2. Focus first Karaoke Suggestions card and verify its 1.04x scaled bounds
    // stay strictly inside the horizontal ListView viewport.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    final Finder firstCard = find.ancestor(
      of: find.text('Sweet Caroline (Karaoke)'),
      matching: find.byType(TvFocusCard),
    );
    final Finder scaledCardBox = find
        .descendant(
          of: firstCard,
          matching: find.byType(Container),
        )
        .first;
    final RenderBox cardRenderBox =
        tester.renderObject<RenderBox>(scaledCardBox);
    final Rect scaledCardRect = MatrixUtils.transformRect(
      cardRenderBox.getTransformTo(null),
      Offset.zero & cardRenderBox.size,
    );

    final Finder railList = find.ancestor(
      of: firstCard,
      matching: find.byType(ListView),
    );
    final Rect railRect = tester.getRect(railList);

    expect(scaledCardRect.left, greaterThanOrEqualTo(railRect.left));
    expect(scaledCardRect.top, greaterThanOrEqualTo(railRect.top));
    expect(scaledCardRect.bottom, lessThanOrEqualTo(railRect.bottom));
    expect(scaledCardRect.right, lessThanOrEqualTo(railRect.right));

    // 3. TvFocusCard no longer renders the 3.0dp interior top accent bar.
    expect(
      find.descendant(
        of: find.byType(TvFocusCard),
        matching: find.byWidgetPredicate(
          (Widget w) =>
              w is Positioned &&
              w.top == 0 &&
              w.left == 0 &&
              w.right == 0 &&
              w.child is Container &&
              (w.child as Container).constraints?.maxHeight == 3.0,
        ),
      ),
      findsNothing,
    );
  });

  testWidgets(
      'Karaoke shelf plays directly with Lyrics OFF and Songs shelf plays directly with Lyrics ON',
      (WidgetTester tester) async {
    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    // Tap Karaoke Suggestions card -> plays immediately without TvSearchModal and Lyrics OFF.
    await tester.tap(find.text('Sweet Caroline (Karaoke)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(TvSearchModal), findsNothing);
    expect(find.byType(LyricsOverlay), findsNothing);
    expect(find.text('Lyrics: OFF'), findsOneWidget);
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'load' &&
            (c.arguments as Map<Object?, Object?>)['lyricsActive'] == false,
      ),
      isTrue,
    );

    // Return to idle stage and tap a Songs card -> plays immediately with Lyrics ON.
    await tester.tap(find.text('Stage'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.ensureVisible(find.text('Blinding Lights - The Weeknd'));
    await tester.pump();
    await tester.tap(find.text('Blinding Lights - The Weeknd'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(TvSearchModal), findsNothing);
    expect(find.byType(LyricsOverlay), findsOneWidget);
    expect(find.text('Lyrics: ON'), findsOneWidget);
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'load' &&
            (c.arguments as Map<Object?, Object?>)['lyricsActive'] == true,
      ),
      isTrue,
    );
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'home video card opens action dialog when queue is non-empty and Recent Plays plays directly',
      (WidgetTester tester) async {
    await testDb.saveSingerSongPref(
      singerName: 'Alex',
      videoId: 'rec-1',
      title: 'Saved Classic Song',
      semitoneOffset: -2,
      tempoMultiplier: 1.0,
      vocalCutDefault: false,
      lyricsDefault: true,
      channelName: 'Classic Channel',
      durationSec: 195,
      thumbnailUrl: 'https://example.invalid/rec1.jpg',
    );
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(fakeExtractor),
        lyricsRepositoryProvider
            .overrideWithValue(_WidgetFakeLyricsRepository()),
        appDatabaseProvider.overrideWithValue(testDb),
        karaokePlayerControllerProvider.overrideWithValue(player),
      ],
    );
    addTearDown(container.dispose);

    await container.read(stageControllerProvider.notifier).hydrateFromDatabase();
    await container.read(stageControllerProvider.notifier).enqueue(
          const YoutubeTrack(
            videoId: 'q-existing',
            title: 'Already Queued',
            channelName: 'Queue Channel',
            durationSec: 200,
            thumbnailUrl: 'https://example.invalid/q.jpg',
          ),
          playIfIdle: false,
        );

    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const StageScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Recent Plays row renders the persisted entry.
    await tester.ensureVisible(find.text('Saved Classic Song'));
    await tester.pump();
    expect(find.text('Saved Classic Song'), findsOneWidget);
    expect(find.text('Key -2'), findsOneWidget);

    // Selecting it while queue is non-empty opens the action dialog.
    await tester.tap(find.text('Saved Classic Song'));
    await tester.pump();
    expect(find.text('Play Now'), findsOneWidget);
    expect(find.text('Add to Queue'), findsOneWidget);
    expect(find.text('Play Next'), findsOneWidget);

    // Choose Play Now -> plays directly recalling Alex's saved -2 st and Lyrics ON.
    await tester.tap(find.text('Play Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(TvSearchModal), findsNothing);
    final StageState stageState = container.read(stageControllerProvider);
    expect(stageState.currentTrack?.videoId, equals('rec-1'));
    expect(stageState.currentTrack?.singerName, equals('Alex'));
    expect(stageState.currentTrack?.semitoneOffset, equals(-2));
    expect(stageState.currentTrack?.lyricsEnabled, isTrue);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'D-pad vertical traversal moves Header -> Karaoke -> Songs -> Recent Plays and back to Header',
      (WidgetTester tester) async {
    await testDb.saveSingerSongPref(
      singerName: 'Sam',
      videoId: 'rec-nav',
      title: 'Nav Recent Track',
      semitoneOffset: 0,
      tempoMultiplier: 1.0,
      vocalCutDefault: false,
      lyricsDefault: false,
      channelName: 'Nav Channel',
      durationSec: 180,
      thumbnailUrl: 'https://example.invalid/nav.jpg',
    );
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(fakeExtractor),
        lyricsRepositoryProvider
            .overrideWithValue(_WidgetFakeLyricsRepository()),
        appDatabaseProvider.overrideWithValue(testDb),
        karaokePlayerControllerProvider.overrideWithValue(player),
      ],
    );
    addTearDown(container.dispose);
    await container.read(stageControllerProvider.notifier).hydrateFromDatabase();

    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const StageScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    String? focusedDebugLabel() => FocusManager.instance.primaryFocus?.debugLabel;

    // Starts on Search button in header.
    expect(focusedDebugLabel(), equals('IdleSearchBtn'));

    // DOWN -> Karaoke -> Songs -> Recent Plays.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedDebugLabel(), equals('IdleKaraoke0'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(focusedDebugLabel(), equals('IdleSong0'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(focusedDebugLabel(), equals('IdleRecent0'));

    // UP -> Songs -> Karaoke -> Header (scrolls back to top).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(focusedDebugLabel(), equals('IdleSong0'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(focusedDebugLabel(), equals('IdleKaraoke0'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(focusedDebugLabel(), equals('IdleSearchBtn'));
    expect(find.text('Scan with your phone to queue a song'), findsOneWidget);
  });

  testWidgets(
      'Play Now from Search removes action dialog immediately without ghost or loading toast',
      (WidgetTester tester) async {
    await pumpStage(tester);
    final int baselineFadeTransitions =
        tester.widgetList(find.byType(FadeTransition)).length;

    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Bohemian Rhapsody (Karaoke)'));
    await tester.pump();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('Play Now'), findsOneWidget);
    expect(find.text('Add to Queue'), findsOneWidget);
    expect(find.text('Play Next'), findsOneWidget);

    await tester.tap(find.text('Play Now'));
    await tester.pump();

    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Play Now'), findsNothing);
    expect(find.text('Add to Queue'), findsNothing);
    expect(find.text('Play Next'), findsNothing);
    expect(find.textContaining('Loading '), findsNothing);
    // Allow TvSearchModal's exit slide to finish so its TextField unmounts.
    await tester.pump(const Duration(milliseconds: 250));
    expect(
      tester.widgetList(find.byType(FadeTransition)).length,
      lessThanOrEqualTo(baselineFadeTransitions),
    );
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);
  });

  testWidgets(
      'buffering shows bare floating CircularProgressIndicator with no card or text',
      (WidgetTester tester) async {
    await pumpStage(tester);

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
      status: KaraokePlaybackStatus.buffering,
      isPlaying: false,
      positionMs: 0,
      durationMs: 354000,
    );
    await tester.pump();

    final Finder spinner = find.byType(CircularProgressIndicator);
    expect(spinner, findsOneWidget);
    expect(find.text('Buffering...'), findsNothing);
    expect(find.text('Resolving YouTube stream...'), findsNothing);
    expect(find.text('Refreshing expired stream...'), findsNothing);

    // Ensure no decorated card Container wraps the loading spinner directly.
    final Iterable<Container> ancestors = tester.widgetList<Container>(
      find.ancestor(of: spinner, matching: find.byType(Container)),
    );
    for (final Container container in ancestors) {
      expect(container.decoration, isNull);
    }

    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);
  });

  testWidgets(
      'gates buffering spinner on Android until KaraokeVideoSurface finishes creation and resets on Idle',
      (WidgetTester tester) async {
    Completer<void> createCompleter = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platformViewsChannel, (MethodCall call) async {
      if (call.method == 'create') {
        await createCompleter.future;
      }
      return null;
    });

    await pumpStage(tester);

    Future<void> startBohemianFromSearch() async {
      await tester.tap(find.text('Search YouTube'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Bohemian');
      await tester.tap(find.text('Search'));
      await tester.pump();
      await tester.tap(
        find.descendant(
          of: find.byType(TvSearchModal),
          matching: find.text('Bohemian Rhapsody (Karaoke)'),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Play Now'));
      await tester.pump();
    }

    // First track: platform view create is still pending -> spinner must NOT mount.
    await startBohemianFromSearch();
    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.buffering,
      isPlaying: false,
      positionMs: 0,
      durationMs: 354000,
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);

    // Complete platform view creation -> spinner now mounts cleanly.
    createCompleter.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // Return to Idle -> _videoSurfaceCreated resets.
    await tester.tap(find.text('Stage'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // Second track: hold create open again -> spinner waits again.
    createCompleter = Completer<void>();
    await startBohemianFromSearch();
    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.buffering,
      isPlaying: false,
      positionMs: 0,
      durationMs: 354000,
    );
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);

    createCompleter.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets(
      'BACK from Search-launched non-first video restores Search query, results, and focus',
      (WidgetTester tester) async {
    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Play the 2nd Search result.
    await tester.tap(find.text("Don't Stop Believin' (Karaoke)"));
    await tester.pump();
    await tester.tap(find.text('Play Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 10000,
      durationMs: 251000,
    );
    await tester.pump();

    // First BACK hides HUD; second BACK returns to Search with focus on 2nd result.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Pause'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(TvSearchModal), findsOneWidget);
    expect(find.text('Press BACK again to exit'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      equals('Bohemian'),
    );
    expect(
      find.descendant(
        of: find.byType(TvSearchModal),
        matching: find.text('Bohemian Rhapsody (Karaoke)'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(TvSearchModal),
        matching: find.text("Don't Stop Believin' (Karaoke)"),
      ),
      findsOneWidget,
    );
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchResult:1'),
    );

    // Ensure no blur/Opacity widgets were introduced on our Search cards/layout.
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(
      find.descendant(
        of: find.byType(GridView),
        matching: find.byType(AnimatedOpacity),
      ),
      findsNothing,
    );

    // BACK from Search goes to Home (no exit toast), then BACK on Home prompts exit.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(TvSearchModal), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);
    expect(find.text('Press BACK again to exit'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Press BACK again to exit'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'BACK from Home-launched Karaoke and Songs cards moves them to RECENT PLAYS and focuses Recent Plays',
      (WidgetTester tester) async {
    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    // 1. Play 2nd card in KARAOKE SUGGESTIONS.
    await tester.ensureVisible(find.text('Mr. Brightside (Karaoke)'));
    await tester.pump();
    await tester.tap(find.text('Mr. Brightside (Karaoke)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );

    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 12000,
      durationMs: 222000,
    );
    await tester.pump();

    // Hide HUD, then exit video -> Mr. Brightside moved to RECENT PLAYS so focus lands on IdleRecent0.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();

    expect(find.byType(TvSearchModal), findsNothing);
    expect(find.text('Press BACK again to exit'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('IdleRecent0'),
    );

    // Mr. Brightside should only exist in RECENT PLAYS, not KARAOKE SUGGESTIONS.
    final List<HomeVideoShelf> shelvesAfterKaraoke = tester
        .widgetList<HomeVideoShelf>(find.byType(HomeVideoShelf))
        .toList();
    expect(
      shelvesAfterKaraoke[0].items.map((HomeShelfCardData c) => c.track.videoId),
      isNot(contains('hk-2')),
    );
    expect(
      shelvesAfterKaraoke[2].items.map((HomeShelfCardData c) => c.track.videoId),
      contains('hk-2'),
    );

    // 2. Play 2nd card in SONGS.
    await tester.ensureVisible(find.text('Shallow - Lady Gaga'));
    await tester.pump();
    await tester.tap(find.text('Shallow - Lady Gaga'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );

    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 8000,
      durationMs: 216000,
    );
    await tester.pump();

    // Hide HUD, then exit video -> Shallow moved to RECENT PLAYS so focus lands on IdleRecent0.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();

    expect(find.byType(TvSearchModal), findsNothing);
    expect(find.text('Press BACK again to exit'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('IdleRecent0'),
    );

    final List<HomeVideoShelf> shelvesAfterSong = tester
        .widgetList<HomeVideoShelf>(find.byType(HomeVideoShelf))
        .toList();
    expect(
      shelvesAfterSong[1].items.map((HomeShelfCardData c) => c.track.videoId),
      isNot(contains('hs-2')),
    );
    expect(
      shelvesAfterSong[2].items.map((HomeShelfCardData c) => c.track.videoId),
      contains('hs-2'),
    );

    // Next BACK on idle Home shows exit prompt.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Press BACK again to exit'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'hydrated Recent Plays are excluded from Karaoke and Songs shelves',
      (WidgetTester tester) async {
    await testDb.saveSingerSongPref(
      singerName: 'Alex',
      videoId: 'hk-1',
      title: 'Sweet Caroline (Karaoke)',
      semitoneOffset: 0,
      tempoMultiplier: 1.0,
      vocalCutDefault: false,
      lyricsDefault: false,
      channelName: 'Sing King',
      durationSec: 205,
      thumbnailUrl: 'https://example.invalid/hk1.jpg',
    );
    await testDb.saveSingerSongPref(
      singerName: 'Sam',
      videoId: 'hs-1',
      title: 'Blinding Lights - The Weeknd',
      semitoneOffset: 1,
      tempoMultiplier: 1.0,
      vocalCutDefault: false,
      lyricsDefault: true,
      channelName: 'The Weeknd',
      durationSec: 200,
      thumbnailUrl: 'https://example.invalid/hs1.jpg',
    );

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(fakeExtractor),
        lyricsRepositoryProvider
            .overrideWithValue(_WidgetFakeLyricsRepository()),
        appDatabaseProvider.overrideWithValue(testDb),
        karaokePlayerControllerProvider.overrideWithValue(player),
      ],
    );
    addTearDown(container.dispose);
    await container.read(stageControllerProvider.notifier).hydrateFromDatabase();

    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const StageScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final List<HomeVideoShelf> shelves = tester
        .widgetList<HomeVideoShelf>(find.byType(HomeVideoShelf))
        .toList();
    expect(shelves, hasLength(3));
    expect(
      shelves[0].items.map((HomeShelfCardData c) => c.track.videoId).toList(),
      equals(<String>['hk-2']),
    );
    expect(
      shelves[1].items.map((HomeShelfCardData c) => c.track.videoId).toList(),
      equals(<String>['hs-2']),
    );
    expect(
      shelves[2].items.map((HomeShelfCardData c) => c.track.videoId).toSet(),
      equals(<String>{'hk-1', 'hs-1'}),
    );
  });

  testWidgets(
      'Load More button appears on Karaoke and Songs (not Recent Plays), appends items, moves focus, handles retry, and hides when exhausted',
      (WidgetTester tester) async {
    fakeExtractor.karaokeLoadMoreError =
        const StreamExtractionException('Network hiccup');
    fakeExtractor.karaokePage2 = const <YoutubeTrack>[
      YoutubeTrack(
        videoId: 'hk-3',
        title: 'Livin on a Prayer (Karaoke)',
        channelName: 'Sing King',
        durationSec: 250,
        thumbnailUrl: 'https://example.invalid/hk3.jpg',
      ),
    ];
    fakeExtractor.songsPage2 = const <YoutubeTrack>[
      YoutubeTrack(
        videoId: 'hs-3',
        title: 'As It Was - Harry Styles',
        channelName: 'Harry Styles',
        durationSec: 167,
        thumbnailUrl: 'https://example.invalid/hs3.jpg',
      ),
    ];

    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    // Only Karaoke and Songs show Load More; Recent Plays never does.
    final Finder karaokeShelf = find.byWidgetPredicate(
      (Widget w) => w is HomeVideoShelf && w.title == 'KARAOKE SUGGESTIONS',
    );
    final Finder songsShelf = find.byWidgetPredicate(
      (Widget w) => w is HomeVideoShelf && w.title == 'SONGS',
    );
    final Finder recentShelf = find.byWidgetPredicate(
      (Widget w) => w is HomeVideoShelf && w.title == 'RECENT PLAYS',
    );

    expect(
      find.descendant(of: karaokeShelf, matching: find.text('Load More')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: songsShelf, matching: find.text('Load More')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: recentShelf, matching: find.text('Load More')),
      findsNothing,
    );

    // Zero blur/Opacity widgets on Home with Load More cards.
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);

    // Tapping Karaoke Load More on error shows Retry and keeps existing cards.
    final Finder karaokeLoadMore =
        find.descendant(of: karaokeShelf, matching: find.text('Load More'));
    await tester.ensureVisible(karaokeLoadMore);
    await tester.pump();
    await tester.tap(karaokeLoadMore);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.descendant(of: karaokeShelf, matching: find.text('Retry')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: karaokeShelf,
        matching: find.text('Sweet Caroline (Karaoke)'),
      ),
      findsOneWidget,
    );

    // Clear error and retry -> appends hk-3, moves focus to KARAOKE SUGGESTIONS:2, hides Load More.
    fakeExtractor.karaokeLoadMoreError = null;
    await tester.tap(
      find.descendant(of: karaokeShelf, matching: find.text('Retry')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.descendant(
        of: karaokeShelf,
        matching: find.text('Livin on a Prayer (Karaoke)'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: karaokeShelf, matching: find.text('Load More')),
      findsNothing,
    );
    expect(
      find.descendant(of: karaokeShelf, matching: find.text('Retry')),
      findsNothing,
    );
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('KARAOKE SUGGESTIONS:2'),
    );
  });

  testWidgets(
      'BACK from RECENT PLAYS video restores focus on that card in RECENT PLAYS',
      (WidgetTester tester) async {
    await testDb.saveSingerSongPref(
      singerName: 'Alex',
      videoId: 'rec-back-1',
      title: 'Saved Recent Hit',
      semitoneOffset: -1,
      tempoMultiplier: 1.0,
      vocalCutDefault: false,
      lyricsDefault: false,
      channelName: 'Classic Channel',
      durationSec: 200,
      thumbnailUrl: 'https://example.invalid/recback1.jpg',
    );
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(fakeExtractor),
        lyricsRepositoryProvider
            .overrideWithValue(_WidgetFakeLyricsRepository()),
        appDatabaseProvider.overrideWithValue(testDb),
        karaokePlayerControllerProvider.overrideWithValue(player),
      ],
    );
    addTearDown(container.dispose);
    await container.read(stageControllerProvider.notifier).hydrateFromDatabase();

    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: const StageScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.ensureVisible(find.text('Saved Recent Hit'));
    await tester.pump();
    await tester.tap(find.text('Saved Recent Hit'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 5000,
      durationMs: 200000,
    );
    await tester.pump();

    // Hide HUD, then exit video -> focus returns to IdleRecent0.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();

    expect(find.byType(TvSearchModal), findsNothing);
    expect(find.text('Press BACK again to exit'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('IdleRecent0'),
    );
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'queueing from HUD Search keeps Home origin, while Play Now updates origin to Search',
      (WidgetTester tester) async {
    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    // Start from Home (KARAOKE SUGGESTIONS:0).
    await tester.tap(find.text('Sweet Caroline (Karaoke)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 5000,
      durationMs: 205000,
    );
    await tester.pump();

    // Open Search from HUD, add a track to queue (do NOT play), close Search.
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.tap(find.text("Don't Stop Believin' (Karaoke)"));
    await tester.pump();
    await tester.tap(find.text('Add to Queue'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    // Hide HUD, then BACK exits back to Home with focus on Sweet Caroline (IdleKaraoke0).
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(TvSearchModal), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('IdleRecent0'),
    );

    // Start again from Home, open Search from HUD, and Play Now a Search result.
    await tester.pump(const Duration(milliseconds: 200));
    await tester.ensureVisible(find.text('Sweet Caroline (Karaoke)').first);
    await tester.pump();
    await tester.tap(find.text('Sweet Caroline (Karaoke)').first);
    await tester.pump();
    await tester.tap(find.text('Play Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 5000,
      durationMs: 205000,
    );
    await tester.pump();

    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    // Existing results are already preserved; pick the 2nd result and Play Now.
    await tester.tap(
      find.descendant(
        of: find.byType(TvSearchModal),
        matching: find.text("Don't Stop Believin' (Karaoke)"),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Play Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 5000,
      durationMs: 251000,
    );
    await tester.pump();

    // Hide HUD, then BACK returns to Search with focus on the new video (TvSearchResult:1).
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();

    expect(find.byType(TvSearchModal), findsOneWidget);
    expect(find.text('Press BACK again to exit'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchResult:1'),
    );
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'BACK on video error overlay returns directly to previous screen without exit prompt',
      (WidgetTester tester) async {
    fakeExtractor.resolveError = ArgumentError('No host specified in URI');
    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    // Error when launched from Home -> first BACK returns to Home with focus on card.
    await tester.tap(find.text('Mr. Brightside (Karaoke)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.text('Could not load this song. Please try again.'),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(TvSearchModal), findsNothing);
    expect(find.text('Press BACK again to exit'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('IdleRecent0'),
    );

    // Error when launched from Search -> first BACK returns to Search with focus on card.
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text("Don't Stop Believin' (Karaoke)"));
    await tester.pump();
    await tester.tap(find.text('Play Now'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      find.text('Could not load this song. Please try again.'),
      findsOneWidget,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump();
    expect(find.byType(TvSearchModal), findsOneWidget);
    expect(find.text('Press BACK again to exit'), findsNothing);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchResult:1'),
    );
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'mid-animation frames for modals, drawer, HUD, and dialogs use zero blur/Opacity and exclude focus immediately on exit',
      (WidgetTester tester) async {
    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    void assertHardwareSafe() {
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(Opacity), findsNothing);
      expect(find.byType(AnimatedOpacity), findsNothing);
    }

    // 1. Open Settings -> mid-animation (70ms) -> close -> immediate ExcludeFocus & unmount after exit.
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    assertHardwareSafe();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    final ExcludeFocus settingsExitGuard = tester.widget<ExcludeFocus>(
      find
          .ancestor(
            of: find.text('Appearance'),
            matching: find.byType(ExcludeFocus),
          )
          .first,
    );
    expect(settingsExitGuard.excluding, isTrue);
    await tester.pump(const Duration(milliseconds: 70));
    assertHardwareSafe();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Appearance'), findsNothing);

    // 2. Open Drawer -> mid-animation -> close -> immediate ExcludeFocus & unmount after exit.
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    assertHardwareSafe();
    await tester.pump(const Duration(milliseconds: 200));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    final ExcludeFocus drawerExitGuard = tester.widget<ExcludeFocus>(
      find
          .ancestor(
            of: find.text('Stage Controls'),
            matching: find.byType(ExcludeFocus),
          )
          .first,
    );
    expect(drawerExitGuard.excluding, isTrue);
    await tester.pump(const Duration(milliseconds: 70));
    assertHardwareSafe();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Stage Controls'), findsNothing);

    // 3. Open Search -> open Action Dialog -> mid-animation -> Cancel exits smoothly.
    // Note: TextField's internal InputDecorator renders a built-in 20ms AnimatedOpacity
    // for hint text, so verify our Search GridView and Dialog wrappers stay Opacity-free.
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(
      find.descendant(
        of: find.byType(GridView),
        matching: find.byType(AnimatedOpacity),
      ),
      findsNothing,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(find.byType(TextField), 'Bohemian');
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Bohemian Rhapsody (Karaoke)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(AnimatedOpacity),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    await tester.pump(const Duration(milliseconds: 150));

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(Dialog), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
      'LyricsOverlay and TransitionBanner glide via AnimatedPositioned when HUD toggles',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: Stack(
            children: <Widget>[
              const LyricsOverlay(
                lyrics: SyncedLyrics(
                  trackName: 'Glide Song',
                  artistName: 'Test',
                  lines: <LyricLine>[
                    LyricLine(timestampMs: 0, text: 'Gliding line'),
                  ],
                ),
                isLoading: false,
                positionMs: 0,
                isPlaying: false,
                tempo: 1.0,
                hudVisible: true,
              ),
              TransitionBanner(
                transition: const OutroTransition(
                  remainingSeconds: 4,
                  nextTrack: QueueItem(
                    id: 'next-1',
                    videoId: 'v-next',
                    title: 'Next Song',
                    channelName: 'Channel',
                    durationSec: 200,
                    thumbnailUrl: '',
                    singerName: 'Alex',
                    semitoneOffset: 0,
                    tempoMultiplier: 1.0,
                    vocalCut: false,
                    vocalVolume: 1.0,
                    lyricsEnabled: false,
                  ),
                ),
                hudVisible: true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.descendant(
        of: find.byType(LyricsOverlay),
        matching: find.byType(AnimatedPositioned),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(TransitionBanner),
        matching: find.byType(AnimatedPositioned),
      ),
      findsOneWidget,
    );
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);
  });

  testWidgets(
      'MediaQuery disableAnimations collapses modal and drawer transitions immediately',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          streamExtractorProvider.overrideWithValue(fakeExtractor),
          lyricsRepositoryProvider
              .overrideWithValue(_WidgetFakeLyricsRepository()),
          appDatabaseProvider.overrideWithValue(testDb),
          karaokePlayerControllerProvider.overrideWithValue(player),
        ],
        child: MediaQuery(
          data: const MediaQueryData(
            size: Size(960, 540),
            disableAnimations: true,
          ),
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const StageScreen(),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();
    expect(find.text('Appearance'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Appearance'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    expect(find.text('Stage Controls'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.text('Stage Controls'), findsNothing);
  });

  testWidgets(
      'TvSearchModal swaps Search/Karaoke buttons, auto-edits only on entry, and clamps D-pad edges',
      (WidgetTester tester) async {
    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    // 1. Opening from Home's "Search YouTube" auto-focuses the TextField (keyboard).
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(TvSearchModal), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchTextField'),
    );

    // Search confirmation button sits to the left of the Karaoke toggle button.
    final Rect searchBtnRect = tester.getRect(find.text('Search'));
    final Rect karaokeBtnRect = tester.getRect(find.text('Karaoke: ON'));
    expect(searchBtnRect.right, lessThanOrEqualTo(karaokeBtnRect.left));

    // Zero blur/Opacity widgets introduced by TvSearchModal itself.
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);

    // 2. Pressing Up while editing the search bar never wraps to suggestions.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchTextField'),
    );

    // Moving Right past empty input lands on Search button, and Left returns to hover bar (NOT TextField).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchSubmitBtn'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchBar'),
    );

    // Pressing Up while hovering the search bar also clamps (does not wrap).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchBar'),
    );

    // Pressing OK/Select on hovered TvSearchBar enters TvSearchTextField edit mode.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchTextField'),
    );

    // 3. Pressing Down enters suggestions; pressing Down from bottom row clamps (does not wrap to top).
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchFirstSuggestion'),
    );

    // Step Down until focus stops changing (guaranteed bottom row of suggestions).
    FocusNode? prevNode;
    for (int i = 0; i < 6; i++) {
      prevNode = FocusManager.instance.primaryFocus;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        isNot(anyOf(
          'TvSearchBar',
          'TvSearchTextField',
          'TvSearchSubmitBtn',
          'TvSearchKaraokeToggle',
          'TvSearchCloseBtn',
        )),
      );
      if (FocusManager.instance.primaryFocus == prevNode) {
        break;
      }
    }
    expect(FocusManager.instance.primaryFocus, equals(prevNode));

    // Step Up until reaching the top bar -> must land on hover TvSearchBar / button, never TvSearchTextField.
    for (int i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      final String? label = FocusManager.instance.primaryFocus?.debugLabel;
      if (label == 'TvSearchBar' ||
          label == 'TvSearchSubmitBtn' ||
          label == 'TvSearchKaraokeToggle' ||
          label == 'TvSearchCloseBtn') {
        break;
      }
      expect(label, isNot(equals('TvSearchTextField')));
    }
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      anyOf(
        'TvSearchBar',
        'TvSearchSubmitBtn',
        'TvSearchKaraokeToggle',
        'TvSearchCloseBtn',
      ),
    );
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      isNot(equals('TvSearchTextField')),
    );

    // Close search, start a video from Home, open HUD Search -> auto-focuses TvSearchTextField.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Sweet Caroline (Karaoke)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(TvSearchModal), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      equals('TvSearchTextField'),
    );

    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'Android BACK KeyUp is handled and duplicate popRoute in Search never triggers exit prompt',
      (WidgetTester tester) async {
    await pumpStage(tester);
    await tester.pump(const Duration(milliseconds: 50));

    // 1. Open Search -> KeyDown(goBack) + KeyUp(goBack) + duplicate popRoute.
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(TvSearchModal), findsOneWidget);

    final bool downHandled = await tester.sendKeyDownEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    expect(downHandled, isTrue);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    final bool upHandled = await tester.sendKeyUpEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    expect(upHandled, isTrue);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(TvSearchModal), findsNothing);
    expect(find.text('Press BACK again to exit'), findsNothing);

    // 2. Reverse order: popRoute fires first, then KeyDown(goBack) + KeyUp(goBack).
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.tap(find.text('Search YouTube'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(TvSearchModal), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.sendKeyDownEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await tester.pump();
    await tester.sendKeyUpEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.byType(TvSearchModal), findsNothing);
    expect(find.text('Press BACK again to exit'), findsNothing);

    // 3. After dedup window elapses, standalone popRoute on idle Home prompts exit.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('Press BACK again to exit'), findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
  });

  group('Minimize / Maximize player with docked lyrics', () {
    Rect globalRectOf(WidgetTester tester, Finder finder) {
      final RenderBox box = tester.renderObject<RenderBox>(finder);
      return MatrixUtils.transformRect(
        box.getTransformTo(null),
        Offset.zero & box.size,
      );
    }

    testWidgets(
        'minimizing from Home turns lyrics ON, unmounts SurfaceView without stop, replaces logo with Maximize, and BACK maximizes',
        (WidgetTester tester) async {
      await pumpStage(tester);
      await tester.pump(const Duration(milliseconds: 50));

      // Start Karaoke shelf video (defaults to Lyrics OFF).
      await tester.tap(find.text('Sweet Caroline (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(KaraokeVideoSurface), findsOneWidget);
      expect(find.text('Minimize'), findsOneWidget);
      calls.clear();

      // Minimize player.
      await tester.tap(find.text('Minimize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull);
      expect(find.byType(KaraokeVideoSurface), findsNothing);
      expect(
        calls.where((MethodCall c) => c.method == 'stop'),
        isEmpty,
      );
      expect(
        calls.any(
          (MethodCall c) =>
              c.method == 'setLyricsActive' &&
              (c.arguments as Map<Object?, Object?>)['enabled'] == true,
        ),
        isTrue,
      );

      // Home logo/name replaced by Maximize button and focused.
      expect(find.text('StageCast TV'), findsNothing);
      expect(find.text('Maximize'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('HomeMaximizeBtn'),
      );

      // Verify D-pad traversal from Maximize across top bar and down to shelves.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('IdleSearchBtn'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('HomeMaximizeBtn'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('IdleKaraoke0'),
      );

      // Docked LyricsOverlay is shown at bottom at full-player font size (36sp / 24sp).
      final Finder lyricsFinder = find.byType(LyricsOverlay);
      expect(lyricsFinder, findsOneWidget);
      expect(tester.widget<LyricsOverlay>(lyricsFinder).docked, isTrue);
      final Text dockedActiveLine = tester.widget<Text>(
        find.descendant(
          of: lyricsFinder,
          matching: find.text('Is this the real life?'),
        ),
      );
      final Text dockedNextLine = tester.widget<Text>(
        find.descendant(
          of: lyricsFinder,
          matching: find.text('Is this just fantasy?'),
        ),
      );
      expect(dockedActiveLine.style?.fontSize, 36.0);
      expect(dockedNextLine.style?.fontSize, 24.0);

      final Rect lyricsRect = globalRectOf(tester, lyricsFinder);
      final Rect navRect = globalRectOf(
        tester,
        find.byType(Navigator).last,
      );
      expect(navRect.bottom, lessThanOrEqualTo(lyricsRect.top + 0.01));

      calls.clear();

      // BACK on minimized Home maximizes back to full-screen player and restores lyrics OFF.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(KaraokeVideoSurface), findsOneWidget);
      expect(find.text('Minimize'), findsOneWidget);
      expect(find.text('Press BACK again to exit'), findsNothing);
      expect(find.text('Lyrics: OFF'), findsOneWidget);
      expect(find.byType(LyricsOverlay), findsNothing);
      expect(
        calls.any(
          (MethodCall c) =>
              c.method == 'setLyricsActive' &&
              (c.arguments as Map<Object?, Object?>)['enabled'] == false,
        ),
        isTrue,
      );

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets(
        'minimizing a song with lyrics already ON keeps lyrics ON after maximizing and matches full-player font sizes',
        (WidgetTester tester) async {
      await pumpStage(tester);
      await tester.pump(const Duration(milliseconds: 50));

      // SONGS shelf defaults to Lyrics ON.
      await tester.ensureVisible(find.text('Blinding Lights - The Weeknd'));
      await tester.pump();
      await tester.tap(find.text('Blinding Lights - The Weeknd'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(KaraokeVideoSurface), findsOneWidget);
      expect(find.text('Lyrics: ON'), findsOneWidget);

      final Finder fullLyricsFinder = find.byType(LyricsOverlay);
      expect(fullLyricsFinder, findsOneWidget);
      final double? fullActiveSize = tester
          .widget<Text>(
            find.descendant(
              of: fullLyricsFinder,
              matching: find.text('Is this the real life?'),
            ),
          )
          .style
          ?.fontSize;
      final double? fullNextSize = tester
          .widget<Text>(
            find.descendant(
              of: fullLyricsFinder,
              matching: find.text('Is this just fantasy?'),
            ),
          )
          .style
          ?.fontSize;

      // Minimize -> focus goes to Home Maximize button, docked lyrics match full-player font sizes.
      await tester.tap(find.text('Minimize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('HomeMaximizeBtn'),
      );

      final Finder dockedLyricsFinder = find.byType(LyricsOverlay);
      expect(dockedLyricsFinder, findsOneWidget);
      expect(tester.widget<LyricsOverlay>(dockedLyricsFinder).docked, isTrue);
      final double? dockedActiveSize = tester
          .widget<Text>(
            find.descendant(
              of: dockedLyricsFinder,
              matching: find.text('Is this the real life?'),
            ),
          )
          .style
          ?.fontSize;
      final double? dockedNextSize = tester
          .widget<Text>(
            find.descendant(
              of: dockedLyricsFinder,
              matching: find.text('Is this just fantasy?'),
            ),
          )
          .style
          ?.fontSize;
      expect(dockedActiveSize, fullActiveSize);
      expect(dockedNextSize, fullNextSize);

      calls.clear();

      // Maximize -> lyrics stay ON (no setLyricsActive(false) call).
      await tester.tap(find.text('Maximize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(KaraokeVideoSurface), findsOneWidget);
      expect(find.text('Lyrics: ON'), findsOneWidget);
      expect(find.byType(LyricsOverlay), findsOneWidget);
      expect(
        calls.any(
          (MethodCall c) =>
              c.method == 'setLyricsActive' &&
              (c.arguments as Map<Object?, Object?>)['enabled'] == false,
        ),
        isFalse,
      );

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets(
        'minimizing from Search returns to Search with Maximize button left of search bar and preserves query',
        (WidgetTester tester) async {
      await pumpStage(tester);
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.text('Search YouTube'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.enterText(find.byType(TextField), 'Bohemian');
      await tester.tap(find.text('Search'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Start playback from Search result.
      await tester.tap(find.text('Bohemian Rhapsody (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Play Now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(KaraokeVideoSurface), findsOneWidget);

      // Minimize -> returns directly to Search modal with Maximize button.
      await tester.tap(find.text('Minimize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull);
      expect(find.byType(TvSearchModal), findsOneWidget);
      expect(find.byType(KaraokeVideoSurface), findsNothing);
      expect(
        find.descendant(
          of: find.byType(TvSearchModal),
          matching: find.text('Bohemian Rhapsody (Karaoke)'),
        ),
        findsOneWidget,
      );
      expect(find.text('Maximize'), findsWidgets);

      final Finder searchMaximizeFinder = find.descendant(
        of: find.byType(TvSearchModal),
        matching: find.text('Maximize'),
      );
      expect(searchMaximizeFinder, findsOneWidget);
      final Rect maximizeRect = globalRectOf(tester, searchMaximizeFinder);
      final Rect searchFieldRect = globalRectOf(
        tester,
        find.descendant(
          of: find.byType(TvSearchModal),
          matching: find.byType(TextField),
        ),
      );
      expect(maximizeRect.right, lessThan(searchFieldRect.left));
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('TvSearchMaximizeBtn'),
      );

      // Verify D-pad traversal from Search Maximize button.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('TvSearchBar'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('TvSearchMaximizeBtn'),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('TvSearchFirstResult'),
      );

      final Rect lyricsRect =
          globalRectOf(tester, find.byType(LyricsOverlay));
      final Rect searchRect =
          globalRectOf(tester, find.byType(TvSearchModal));
      expect(searchRect.bottom, lessThanOrEqualTo(lyricsRect.top + 0.01));

      // Tap Maximize -> remounts SurfaceView & hides Search.
      await tester.tap(searchMaximizeFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(TvSearchModal), findsNothing);
      expect(find.byType(KaraokeVideoSurface), findsOneWidget);

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets(
        'Drawer, Settings, and TrackActionDialog stay strictly above docked lyrics with zero overflows',
        (WidgetTester tester) async {
      await pumpStage(tester);
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.text('Sweet Caroline (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Minimize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final Rect lyricsRect =
          globalRectOf(tester, find.byType(LyricsOverlay));

      // 1. TrackActionDialog (from tapping a Home card while minimized) + barrier.
      await tester.ensureVisible(find.text('Mr. Brightside (Karaoke)'));
      await tester.pump();
      await tester.tap(find.text('Mr. Brightside (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
      expect(find.byType(Dialog), findsOneWidget);
      final Rect dialogRect = globalRectOf(tester, find.byType(Dialog));
      expect(dialogRect.bottom, lessThanOrEqualTo(lyricsRect.top + 0.01));

      final Finder barrierFinder = find.descendant(
        of: find.byType(Navigator).last,
        matching: find.byType(ModalBarrier),
      );
      expect(barrierFinder, findsWidgets);
      final Rect barrierRect = globalRectOf(tester, barrierFinder.last);
      expect(barrierRect.bottom, lessThanOrEqualTo(lyricsRect.top + 0.01));

      // Add to Queue keeps minimized.
      await tester.tap(find.text('Add to Queue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(KaraokeVideoSurface), findsNothing);
      expect(find.text('Controls (1)'), findsOneWidget);

      // 2. StageDrawer stays above lyrics dock and locks Lyrics Display ON.
      await tester.tap(find.text('Controls (1)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
      final Rect drawerRect = globalRectOf(tester, find.byType(StageDrawer));
      expect(drawerRect.bottom, lessThanOrEqualTo(lyricsRect.top + 0.01));

      await tester.tap(find.text('Audio & Sync'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Lyrics Display: ON'), findsOneWidget);
      expect(find.text('Kept on while player is minimized'), findsOneWidget);

      // 3. SettingsModal stays above lyrics dock.
      await tester.tap(
        find.descendant(
          of: find.byType(StageDrawer),
          matching: find.byIcon(Icons.settings_rounded),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
      final Rect settingsRect =
          globalRectOf(tester, find.byType(SettingsModal));
      expect(settingsRect.bottom, lessThanOrEqualTo(lyricsRect.top + 0.01));

      // BACK closes Settings, then Drawer, then remains minimized Home.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(SettingsModal), findsNothing);
      expect(find.byType(KaraokeVideoSurface), findsNothing);

      // 4. Play Now from minimized Home maximizes.
      await tester.ensureVisible(find.text('Mr. Brightside (Karaoke)'));
      await tester.pump();
      await tester.tap(find.text('Mr. Brightside (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Play Now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(KaraokeVideoSurface), findsOneWidget);

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets(
        'auto-advance keeps minimized with lyrics ON and stopping exits minimized mode',
        (WidgetTester tester) async {
      await pumpStage(tester);
      await tester.pump(const Duration(milliseconds: 50));

      // Start Karaoke song (Lyrics OFF), minimize (turns Lyrics ON).
      await tester.tap(find.text('Sweet Caroline (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Minimize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('HomeMaximizeBtn'),
      );

      // Queue second Karaoke song (defaults to Lyrics OFF).
      await tester.ensureVisible(find.text('Mr. Brightside (Karaoke)'));
      await tester.pump();
      await tester.tap(find.text('Mr. Brightside (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Add to Queue'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      calls.clear();

      // Current track ends -> auto-advances to Mr. Brightside while minimized.
      events.add(const <String, Object?>{
        'status': 'ended',
        'isPlaying': false,
        'positionMs': 205000,
        'durationMs': 205000,
        'semitones': 0,
        'pitchMultiplier': 1.0,
        'tempo': 1.0,
      });
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(KaraokeVideoSurface), findsNothing);
      expect(find.text('Maximize'), findsOneWidget);
      final List<String> callLog = calls
          .map((MethodCall c) => '${c.method}:${c.arguments}')
          .toList();
      expect(
        calls.any(
          (MethodCall c) =>
              c.method == 'setLyricsActive' &&
              (c.arguments as Map<Object?, Object?>)['enabled'] == true,
        ),
        isTrue,
        reason: 'Expected setLyricsActive(enabled: true), got: $callLog',
      );

      // Final track ends with empty queue -> auto-exits minimized mode to normal idle Home.
      events.add(const <String, Object?>{
        'status': 'ended',
        'isPlaying': false,
        'positionMs': 222000,
        'durationMs': 222000,
        'semitones': 0,
        'pitchMultiplier': 1.0,
        'tempo': 1.0,
      });
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Maximize'), findsNothing);
      expect(find.text('StageCast TV'), findsOneWidget);
      expect(find.byType(LyricsOverlay), findsNothing);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        equals('IdleSearchBtn'),
      );

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets(
        'keeps setFrameworkHandlesBack true across mount/minimize/dialog pop and renders empty Queue tab without overflow',
        (WidgetTester tester) async {
      final List<bool> frameworkHandlesBackCalls = <bool>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform,
              (MethodCall call) async {
        if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
          frameworkHandlesBackCalls.add(call.arguments as bool);
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      const SyncedLyrics twoLineLyrics = SyncedLyrics(
        trackName: 'Sweet Caroline',
        artistName: 'Neil Diamond',
        lines: <LyricLine>[
          LyricLine(
            timestampMs: 0,
            text:
                'Where it began, I cannot begin to knowing, but then I know it is growing strong across the room',
          ),
          LyricLine(
            timestampMs: 4000,
            text: 'Good times never seemed so good, so good, so good',
          ),
        ],
      );

      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            streamExtractorProvider.overrideWithValue(fakeExtractor),
            lyricsRepositoryProvider.overrideWithValue(
              const _FixedWordSyncedLyricsRepository(twoLineLyrics),
            ),
            appDatabaseProvider.overrideWithValue(testDb),
            karaokePlayerControllerProvider.overrideWithValue(player),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const StageScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Root Navigator may emit false before StageScreen's PopScope registers
      // during initial mount, but settled state must be true.
      expect(frameworkHandlesBackCalls, isNotEmpty);
      expect(frameworkHandlesBackCalls.last, isTrue);
      frameworkHandlesBackCalls.clear();

      // Start video and minimize.
      await tester.tap(find.text('Sweet Caroline (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Minimize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(frameworkHandlesBackCalls, isNot(contains(false)));

      // Open and dismiss TrackActionDialog via BACK -> framework still handles back.
      await tester.ensureVisible(find.text('Mr. Brightside (Karaoke)'));
      await tester.pump();
      await tester.tap(find.text('Mr. Brightside (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(Dialog), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(Dialog), findsNothing);
      expect(frameworkHandlesBackCalls, isNot(contains(false)));

      // Open StageDrawer while minimized with empty queue and 2-line wrapped docked lyric.
      await tester.tap(find.text('Controls (0)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(tester.takeException(), isNull);
      expect(find.textContaining('Queue is empty.'), findsOneWidget);

      final Rect lyricsRect =
          globalRectOf(tester, find.byType(LyricsOverlay));
      final Rect drawerRect = globalRectOf(tester, find.byType(StageDrawer));
      expect(drawerRect.bottom, lessThanOrEqualTo(lyricsRect.top + 0.01));

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets(
        'expanding Stream Diagnostics while minimized auto-reveals full telemetry inside drawer viewport',
        (WidgetTester tester) async {
      await pumpStage(tester);
      tester.view.physicalSize = const Size(1280, 720);
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.text('Sweet Caroline (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Minimize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(find.text('Controls (0)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(find.text('Audio & Sync'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final Finder scrollFinder = find.descendant(
        of: find.byType(StageDrawer),
        matching: find.byType(SingleChildScrollView),
      );
      expect(scrollFinder, findsOneWidget);

      final Finder diagnosticsCardFinder = find.ancestor(
        of: find.text('Stream Diagnostics'),
        matching: find.byType(TvFocusCard),
      );
      final FocusNode diagnosticsFocusNode =
          tester.widget<TvFocusCard>(diagnosticsCardFinder).focusNode!;
      diagnosticsFocusNode.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('STREAM TELEMETRY'), findsOneWidget);
      expect(find.text('Next Track'), findsOneWidget);

      final Rect viewportRect = globalRectOf(tester, scrollFinder);
      final Rect lyricsRect =
          globalRectOf(tester, find.byType(LyricsOverlay));
      final Rect headerRect =
          globalRectOf(tester, find.text('STREAM TELEMETRY'));
      final Rect lastRowRect = globalRectOf(tester, find.text('Next Track'));

      expect(headerRect.top, greaterThanOrEqualTo(viewportRect.top - 0.5));
      expect(lastRowRect.bottom, lessThanOrEqualTo(viewportRect.bottom + 0.5));
      expect(lastRowRect.bottom, lessThanOrEqualTo(lyricsRect.top + 0.01));

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets(
        'tight minimized viewport anchors Stream Diagnostics header and scrolls via D-pad Up/Down',
        (WidgetTester tester) async {
      const SyncedLyrics twoLineLyrics = SyncedLyrics(
        trackName: 'Sweet Caroline',
        artistName: 'Neil Diamond',
        lines: <LyricLine>[
          LyricLine(
            timestampMs: 0,
            text:
                'Where it began, I cannot begin to knowing, but then I know it is growing strong across the room',
          ),
          LyricLine(
            timestampMs: 4000,
            text: 'Good times never seemed so good, so good, so good',
          ),
        ],
      );

      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            streamExtractorProvider.overrideWithValue(fakeExtractor),
            lyricsRepositoryProvider.overrideWithValue(
              const _FixedWordSyncedLyricsRepository(twoLineLyrics),
            ),
            appDatabaseProvider.overrideWithValue(testDb),
            karaokePlayerControllerProvider.overrideWithValue(player),
            settingsStorageProvider
                .overrideWithValue(MemorySettingsStorage()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const StageScreen(),
          ),
        ),
      );
      final ProviderContainer container =
          ProviderScope.containerOf(tester.element(find.byType(StageScreen)));
      await container.read(appSettingsProvider.notifier).setUiScale(1.20);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.ensureVisible(find.text('Sweet Caroline (Karaoke)'));
      await tester.pump();
      await tester.tap(find.text('Sweet Caroline (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Minimize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(find.text('Controls (0)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      await tester.tap(find.text('Audio & Sync'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final Finder scrollFinder = find.descendant(
        of: find.byType(StageDrawer),
        matching: find.byType(SingleChildScrollView),
      );
      final Finder diagnosticsCardFinder = find.ancestor(
        of: find.text('Stream Diagnostics'),
        matching: find.byType(TvFocusCard),
      );
      final FocusNode diagnosticsFocusNode =
          tester.widget<TvFocusCard>(diagnosticsCardFinder).focusNode!;
      diagnosticsFocusNode.requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Expand Stream Diagnostics.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      expect(tester.takeException(), isNull);
      final Rect viewportRect = globalRectOf(tester, scrollFinder);
      final Rect expandedCardRect =
          globalRectOf(tester, diagnosticsCardFinder);
      final Rect headerTitleRect =
          globalRectOf(tester, find.text('Stream Diagnostics'));

      // Confirm this really is a tight viewport where the expanded card overflows.
      expect(expandedCardRect.height, greaterThan(viewportRect.height));
      // Header should be anchored inside the top of the viewport, not scrolled off.
      expect(headerTitleRect.top, greaterThanOrEqualTo(viewportRect.top - 0.5));
      expect(
        headerTitleRect.bottom,
        lessThanOrEqualTo(viewportRect.bottom + 0.5),
      );

      // DPAD_DOWN scrolls down inside the expanded card until Next Track is visible.
      for (int i = 0; i < 6; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 160));
      }
      final Rect lastRowRect = globalRectOf(tester, find.text('Next Track'));
      expect(lastRowRect.bottom, lessThanOrEqualTo(viewportRect.bottom + 0.5));
      expect(diagnosticsFocusNode.hasPrimaryFocus, isTrue);

      // DPAD_UP scrolls back to reveal the header before leaving Stream Diagnostics.
      for (int i = 0; i < 8; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 160));
        if (!diagnosticsFocusNode.hasPrimaryFocus) break;
      }
      expect(diagnosticsFocusNode.hasPrimaryFocus, isFalse);

      final Rect restoredHeaderRect =
          globalRectOf(tester, find.text('Stream Diagnostics'));
      expect(
        restoredHeaderRect.top,
        greaterThanOrEqualTo(viewportRect.top - 0.5),
      );

      final FocusNode? primary = FocusManager.instance.primaryFocus;
      expect(primary, isNotNull);
      final TvFocusButton? focusedButton =
          primary?.context?.findAncestorWidgetOfExactType<TvFocusButton>();
      expect(focusedButton?.label, 'Set 4-Digit PIN & Lock');

      await tester.pump(const Duration(seconds: 6));
    });
  });

  testWidgets(
      'LyricsOverlay advances lines from playbackListenable without parent rebuild',
      (WidgetTester tester) async {
    final ValueNotifier<KaraokePlaybackState> livePlayback =
        ValueNotifier<KaraokePlaybackState>(
      const KaraokePlaybackState(
        status: KaraokePlaybackStatus.playing,
        isPlaying: true,
        positionMs: 0,
        durationMs: 10000,
      ),
    );
    addTearDown(livePlayback.dispose);

    const SyncedLyrics lyrics = SyncedLyrics(
      trackName: 'Live Track',
      artistName: 'Test Artist',
      lines: <LyricLine>[
        LyricLine(timestampMs: 0, endTimestampMs: 2000, text: 'Line one'),
        LyricLine(timestampMs: 2000, endTimestampMs: 4000, text: 'Line two'),
        LyricLine(timestampMs: 4000, endTimestampMs: 6000, text: 'Line three'),
      ],
    );

    int parentBuilds = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: Builder(
            builder: (BuildContext context) {
              parentBuilds++;
              return Stack(
                children: <Widget>[
                  LyricsOverlay(
                    lyrics: lyrics,
                    isLoading: false,
                    positionMs: 0,
                    playbackListenable: livePlayback,
                    isPlaying: false,
                    tempo: 1.0,
                    hudVisible: false,
                    highlightMode: LyricsHighlightMode.line,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    expect(parentBuilds, equals(1));
    expect(find.text('Line one'), findsOneWidget);
    expect(find.text('Line two'), findsOneWidget);

    // Advance within line one -> still no parent rebuild.
    livePlayback.value = livePlayback.value.copyWith(positionMs: 1200);
    await tester.pump();
    expect(parentBuilds, equals(1));
    expect(find.text('Line one'), findsOneWidget);

    // Cross into line two -> LyricsOverlay updates itself, parent never rebuilds.
    livePlayback.value = livePlayback.value.copyWith(positionMs: 2200);
    await tester.pump();
    expect(parentBuilds, equals(1));
    expect(find.text('Line two'), findsOneWidget);
    expect(find.text('Line three'), findsOneWidget);
  });

  group('Player top bar lyrics sync indicator', () {
    const YoutubeTrack testTrack = YoutubeTrack(
      videoId: 'sync-1',
      title: 'Test Song',
      channelName: 'A Very Long Karaoke Channel Name For Truncation Check',
      durationSec: 200,
      thumbnailUrl: 'https://example.invalid/sync1.jpg',
    );

    Future<ProviderContainer> pumpStageWithLyricsOverrides(
      WidgetTester tester, {
      required LyricsRepository lyricsRepo,
      YouTubeCaptionsRepository? captionsRepo,
      StreamExtractorRepository? extractor,
    }) async {
      tester.view.physicalSize = const Size(960, 540);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          streamExtractorProvider.overrideWithValue(extractor ?? fakeExtractor),
          lyricsRepositoryProvider.overrideWithValue(lyricsRepo),
          if (captionsRepo != null)
            youtubeCaptionsRepositoryProvider.overrideWithValue(captionsRepo),
          appDatabaseProvider.overrideWithValue(testDb),
          karaokePlayerControllerProvider.overrideWithValue(player),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const StageScreen(),
          ),
        ),
      );
      await tester.pump();
      return container;
    }

    testWidgets(
      'hides sync label when Lyrics Display is OFF and toggles with button',
      (WidgetTester tester) async {
        const SyncedLyrics wordLyrics = SyncedLyrics(
          trackName: 'Test Song',
          artistName: 'Singer',
          lines: <LyricLine>[
            LyricLine(
              timestampMs: 0,
              text: 'Hello world',
              words: <LyricWord>[
                LyricWord(text: 'Hello ', startMs: 0, endMs: 500),
                LyricWord(text: 'world', startMs: 500, endMs: 1000),
              ],
            ),
          ],
        );

        final ProviderContainer container = await pumpStageWithLyricsOverrides(
          tester,
          lyricsRepo: const _FixedWordSyncedLyricsRepository(wordLyrics),
        );

        await container.read(stageControllerProvider.notifier).playNow(
              testTrack,
              singerName: 'Host',
              defaultLyricsEnabled: false,
            );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.textContaining('Per-Word Sync'), findsNothing);
        expect(find.textContaining('Per-Line Sync'), findsNothing);
        expect(find.textContaining('YouTube Captions'), findsNothing);
        expect(find.textContaining('Loading lyrics...'), findsNothing);

        // Toggle Lyrics ON -> Per-Word Sync appears.
        await tester.tap(find.text('Lyrics: OFF'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.textContaining('Per-Word Sync'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Toggle Lyrics OFF -> label hides again.
        await tester.tap(find.text('Lyrics: ON'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.textContaining('Per-Word Sync'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'shows Loading lyrics... while loading and transitions to Per-Line Sync',
      (WidgetTester tester) async {
        final Completer<SyncedLyrics?> completer = Completer<SyncedLyrics?>();
        final ProviderContainer container = await pumpStageWithLyricsOverrides(
          tester,
          lyricsRepo: _CompleterLyricsRepository(completer),
        );

        await container.read(stageControllerProvider.notifier).playNow(
              testTrack,
              singerName: 'Host',
              defaultLyricsEnabled: true,
            );
        await tester.pump();

        expect(find.textContaining('Loading lyrics...'), findsOneWidget);
        expect(find.textContaining('Per-Line Sync'), findsNothing);
        expect(tester.takeException(), isNull);

        completer.complete(
          const SyncedLyrics(
            trackName: 'Test Song',
            artistName: 'Singer',
            lines: <LyricLine>[
              LyricLine(timestampMs: 0, text: 'Line synced lyric'),
            ],
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(find.textContaining('Loading lyrics...'), findsNothing);
        expect(find.textContaining('Per-Line Sync'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'shows YouTube Captions even when caption track has word timings',
      (WidgetTester tester) async {
        final ProviderContainer container = await pumpStageWithLyricsOverrides(
          tester,
          lyricsRepo: const _NullLyricsRepository(),
          captionsRepo: const _FixedCaptionsRepository(
            SyncedLyrics(
              trackName: 'Test Song',
              artistName: 'Channel',
              lines: <LyricLine>[
                LyricLine(
                  timestampMs: 0,
                  text: 'Caption words',
                  words: <LyricWord>[
                    LyricWord(text: 'Caption ', startMs: 0, endMs: 400),
                    LyricWord(text: 'words', startMs: 400, endMs: 800),
                  ],
                ),
              ],
            ),
          ),
          extractor: _SubtitledFakeExtractor(),
        );

        await container.read(stageControllerProvider.notifier).playNow(
              testTrack,
              singerName: 'Host',
              defaultLyricsEnabled: true,
            );
        await tester.pump();
        await tester.pump();

        expect(find.textContaining('YouTube Captions'), findsOneWidget);
        expect(find.textContaining('Per-Word Sync'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'omits sync label when lyrics and captions are unavailable',
      (WidgetTester tester) async {
        final ProviderContainer container = await pumpStageWithLyricsOverrides(
          tester,
          lyricsRepo: const _NullLyricsRepository(),
          captionsRepo: const _FixedCaptionsRepository(null),
        );

        await container.read(stageControllerProvider.notifier).playNow(
              testTrack,
              singerName: 'Host',
              defaultLyricsEnabled: true,
            );
        await tester.pump();
        await tester.pump();

        expect(find.textContaining('Loading lyrics...'), findsNothing);
        expect(find.textContaining('Per-Word Sync'), findsNothing);
        expect(find.textContaining('Per-Line Sync'), findsNothing);
        expect(find.textContaining('YouTube Captions'), findsNothing);
        expect(find.textContaining('No lyrics'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('Player bar widths, lyrics gap, and footer removal', () {
    const YoutubeTrack testTrack = YoutubeTrack(
      videoId: 'align-1',
      title: 'Underneath the Tree',
      channelName: 'Kelly Clarkson',
      durationSec: 230,
      thumbnailUrl: 'https://example.invalid/align1.jpg',
    );

    for (final double uiScale in <double>[1.0, 0.85]) {
      testWidgets(
        'aligns top bar, lyrics, and bottom dock with gap and no button guide at uiScale=$uiScale',
        (WidgetTester tester) async {
          tester.view.physicalSize = const Size(960, 540);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final ProviderContainer container = ProviderContainer(
            overrides: <Override>[
              streamExtractorProvider.overrideWithValue(fakeExtractor),
              lyricsRepositoryProvider
                  .overrideWithValue(_WidgetFakeLyricsRepository()),
              appDatabaseProvider.overrideWithValue(testDb),
              karaokePlayerControllerProvider.overrideWithValue(player),
              settingsStorageProvider.overrideWithValue(MemorySettingsStorage()),
            ],
          );
          addTearDown(container.dispose);

          await container.read(appSettingsProvider.notifier).setUiScale(uiScale);

          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                theme: ThemeData.dark(useMaterial3: true),
                home: const StageScreen(),
              ),
            ),
          );
          await tester.pump();

          await container.read(stageControllerProvider.notifier).playNow(
                testTrack,
                singerName: 'Host',
                defaultLyricsEnabled: true,
              );
          await tester.pump();

          player.value = const KaraokePlaybackState(
            status: KaraokePlaybackStatus.playing,
            isPlaying: true,
            positionMs: 1000,
            durationMs: 230000,
            semitones: 0,
            pitchMultiplier: 1.0,
            tempo: 1.0,
            videoWidth: 1920,
            videoHeight: 1080,
            isMergedStream: true,
          );
          // Pump enough frames for post-frame dock height measurement and slide animation.
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 300));

          final Finder topBarFinder =
              find.byKey(const ValueKey<String>('playback_hud_top_bar'));
          final Finder bottomDockFinder =
              find.byKey(const ValueKey<String>('playback_hud_bottom_dock'));
          final Finder lyricsContainerFinder = find
              .descendant(
                of: find.byType(LyricsOverlay),
                matching: find.byType(Container),
              )
              .first;

          expect(topBarFinder, findsOneWidget);
          expect(bottomDockFinder, findsOneWidget);
          expect(lyricsContainerFinder, findsOneWidget);

          final Rect topRect = tester.getRect(topBarFinder);
          final Rect lyricsRect = tester.getRect(lyricsContainerFinder);
          final Rect bottomRect = tester.getRect(bottomDockFinder);

          // All three bars share identical left, right, and width.
          expect(lyricsRect.left, closeTo(topRect.left, 0.5));
          expect(lyricsRect.right, closeTo(topRect.right, 0.5));
          expect(lyricsRect.width, closeTo(topRect.width, 0.5));
          expect(bottomRect.left, closeTo(topRect.left, 0.5));
          expect(bottomRect.right, closeTo(topRect.right, 0.5));
          expect(bottomRect.width, closeTo(topRect.width, 0.5));

          // Clean positive gap between lyrics bottom and bottom dock top.
          expect(
            bottomRect.top - lyricsRect.bottom,
            closeTo(LyricsOverlay.defaultHudGap * uiScale, 1.5),
          );

          // No button guide inside the bottom dock (normal mode).
          expect(
            find.descendant(
              of: bottomDockFinder,
              matching: find.byType(TvKeycapHintBar),
            ),
            findsNothing,
          );
          expect(
            find.descendant(of: bottomDockFinder, matching: find.text('Select')),
            findsNothing,
          );
          expect(
            find.descendant(of: bottomDockFinder, matching: find.text('Hide')),
            findsNothing,
          );
          expect(
            find.descendant(of: bottomDockFinder, matching: find.text('MENU')),
            findsNothing,
          );

          // Entering stepper adjust mode still keeps the footer absent.
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await tester.pump();
          expect(
            find.descendant(
              of: bottomDockFinder,
              matching: find.byType(TvKeycapHintBar),
            ),
            findsNothing,
          );
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await tester.pump();

          // Hardware-safety invariant: zero blur or Opacity layers.
          expect(find.byType(BackdropFilter), findsNothing);
          expect(find.byType(Opacity), findsNothing);
          expect(find.byType(AnimatedOpacity), findsNothing);

          // Auto-hide HUD -> lyrics glide down to 27dp physical bottom overscan.
          await tester.pump(kHudAutoHideDuration);
          await tester.pump(const Duration(milliseconds: 300));
          final Rect hiddenLyricsRect = tester.getRect(lyricsContainerFinder);
          expect(540.0 - hiddenLyricsRect.bottom, closeTo(kOverscanVertical, 1.5));
          expect(hiddenLyricsRect.left, closeTo(topRect.left, 0.5));
          expect(hiddenLyricsRect.right, closeTo(topRect.right, 0.5));

          await tester.pump(const Duration(seconds: 6));
        },
      );
    }
  });

  group('Docked LyricsOverlay fixed-height auto-fit', () {
    const String shortLine = 'Short line';
    // 36 chars => ~1303px wide in Ahem 36sp test font (~85% scale on 1128px width),
    // exercising Tier 2 single-line auto-fit.
    const String moderateLine = 'I wanna let my hair down (yeah yeah)';
    const String veryLongLine =
        'This is an extraordinarily long lyric line that definitely exceeds the seventy-two percent single-line width threshold even on a wide screen with room to spare right now';
    const String nextLine = 'While I am staring down your face';

    SyncedLyrics buildLyrics(String activeText, {int startMs = 0}) {
      final List<String> rawWords = activeText.split(' ');
      final List<LyricWord> words = <LyricWord>[];
      int cursor = startMs;
      for (int i = 0; i < rawWords.length; i++) {
        final String token = i == rawWords.length - 1
            ? rawWords[i]
            : '${rawWords[i]} ';
        words.add(
          LyricWord(text: token, startMs: cursor, endMs: cursor + 200),
        );
        cursor += 200;
      }
      return SyncedLyrics(
        trackName: 'Fit Test',
        artistName: 'Tester',
        lines: <LyricLine>[
          LyricLine(timestampMs: startMs, text: activeText, words: words),
          LyricLine(timestampMs: startMs + 10000, text: nextLine),
        ],
      );
    }

    Future<void> pumpDockedStandalone(
      WidgetTester tester, {
      required SyncedLyrics? lyrics,
      required bool isLoading,
      required int positionMs,
      required LyricsHighlightMode mode,
      required double textScale,
    }) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Expanded(
                  child: SizedBox(key: ValueKey<String>('docked_workspace')),
                ),
                LyricsOverlay(
                  docked: true,
                  lyrics: lyrics,
                  isLoading: isLoading,
                  positionMs: positionMs,
                  isPlaying: false,
                  tempo: 1.0,
                  hudVisible: false,
                  textScale: textScale,
                  highlightMode: mode,
                  showCountdownDots: true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Text findActiveTextWidget(
      WidgetTester tester,
      String expectedText,
      LyricsHighlightMode mode,
    ) {
      final Finder overlay = find.byType(LyricsOverlay);
      if (mode == LyricsHighlightMode.word) {
        return tester
            .widgetList<Text>(
              find.descendant(
                of: overlay,
                matching: find.byType(Text),
              ),
            )
            .firstWhere(
              (Text t) => t.textSpan?.toPlainText() == expectedText,
            );
      }
      return tester.widget<Text>(
        find.descendant(of: overlay, matching: find.text(expectedText)),
      );
    }

    for (final LyricsHighlightMode mode in LyricsHighlightMode.values) {
      testWidgets(
          'keeps constant docked height and workspace rect across all states (${mode.name})',
          (WidgetTester tester) async {
        // Loading state
        await pumpDockedStandalone(
          tester,
          lyrics: null,
          isLoading: true,
          positionMs: 0,
          mode: mode,
          textScale: 1.0,
        );
        expect(tester.takeException(), isNull);
        final Rect loadingOverlayRect =
            tester.getRect(find.byType(LyricsOverlay));
        final Rect loadingWorkspaceRect =
            tester.getRect(find.byKey(const ValueKey<String>('docked_workspace')));

        // Countdown dots (before first line at 3500ms)
        await pumpDockedStandalone(
          tester,
          lyrics: buildLyrics(shortLine, startMs: 3500),
          isLoading: false,
          positionMs: 1200,
          mode: mode,
          textScale: 1.0,
        );
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byType(LyricsOverlay)).height,
          equals(loadingOverlayRect.height),
        );
        expect(
          tester.getRect(find.byKey(const ValueKey<String>('docked_workspace'))),
          equals(loadingWorkspaceRect),
        );

        // Tier 1: short 1-line lyric stays at exact 36.0 / 24.0
        await pumpDockedStandalone(
          tester,
          lyrics: buildLyrics(shortLine),
          isLoading: false,
          positionMs: 100,
          mode: mode,
          textScale: 1.0,
        );
        expect(tester.takeException(), isNull);
        final Text shortActive = findActiveTextWidget(tester, shortLine, mode);
        final Text shortNext = tester.widget<Text>(
          find.descendant(
            of: find.byType(LyricsOverlay),
            matching: find.text(nextLine),
          ),
        );
        expect(shortActive.maxLines, equals(1));
        expect(shortActive.style?.fontSize, equals(36.0));
        expect(shortNext.style?.fontSize, equals(24.0));
        expect(
          tester.getRect(find.byType(LyricsOverlay)).height,
          equals(loadingOverlayRect.height),
        );
        expect(
          tester.getRect(find.byKey(const ValueKey<String>('docked_workspace'))),
          equals(loadingWorkspaceRect),
        );

        // Tier 2: moderately long lyric scales down on 1 line (between 72% and 100%)
        await pumpDockedStandalone(
          tester,
          lyrics: buildLyrics(moderateLine),
          isLoading: false,
          positionMs: 100,
          mode: mode,
          textScale: 1.0,
        );
        expect(tester.takeException(), isNull);
        final Text moderateActive =
            findActiveTextWidget(tester, moderateLine, mode);
        expect(moderateActive.maxLines, equals(1));
        final double moderateFontSize = moderateActive.style?.fontSize ?? 0.0;
        expect(moderateFontSize, lessThan(36.0));
        expect(moderateFontSize, greaterThanOrEqualTo(36.0 * 0.72));
        expect(
          tester.getRect(find.byType(LyricsOverlay)).height,
          equals(loadingOverlayRect.height),
        );
        expect(
          tester.getRect(find.byKey(const ValueKey<String>('docked_workspace'))),
          equals(loadingWorkspaceRect),
        );

        // Tier 3: very long lyric falls back to compact 2-line inside same fixed height
        await pumpDockedStandalone(
          tester,
          lyrics: buildLyrics(veryLongLine),
          isLoading: false,
          positionMs: 100,
          mode: mode,
          textScale: 1.0,
        );
        expect(tester.takeException(), isNull);
        final Text longActive =
            findActiveTextWidget(tester, veryLongLine, mode);
        final Text longNext = tester.widget<Text>(
          find.descendant(
            of: find.byType(LyricsOverlay),
            matching: find.text(nextLine),
          ),
        );
        expect(longActive.maxLines, equals(2));
        expect(longActive.style?.fontSize, closeTo(36.0 * 0.66, 0.01));
        expect(longNext.style?.fontSize, closeTo(24.0 * 0.82, 0.01));
        expect(
          tester.getRect(find.byType(LyricsOverlay)).height,
          equals(loadingOverlayRect.height),
        );
        expect(
          tester.getRect(find.byKey(const ValueKey<String>('docked_workspace'))),
          equals(loadingWorkspaceRect),
        );
      });
    }

    for (final double scale in kLyricsScalePresets) {
      testWidgets(
          'keeps constant docked height across short/long lines at textScale $scale',
          (WidgetTester tester) async {
        await pumpDockedStandalone(
          tester,
          lyrics: buildLyrics(shortLine),
          isLoading: false,
          positionMs: 100,
          mode: LyricsHighlightMode.sweep,
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        final double shortHeight =
            tester.getRect(find.byType(LyricsOverlay)).height;
        final Rect shortWorkspace = tester
            .getRect(find.byKey(const ValueKey<String>('docked_workspace')));

        await pumpDockedStandalone(
          tester,
          lyrics: buildLyrics(veryLongLine),
          isLoading: false,
          positionMs: 100,
          mode: LyricsHighlightMode.sweep,
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        expect(
          tester.getRect(find.byType(LyricsOverlay)).height,
          equals(shortHeight),
        );
        expect(
          tester
              .getRect(find.byKey(const ValueKey<String>('docked_workspace'))),
          equals(shortWorkspace),
        );
      });
    }

    testWidgets(
        'minimized StageScreen workspace rect stays fixed as lyrics advance from short to very long line',
        (WidgetTester tester) async {
      final SyncedLyrics changingLyrics = SyncedLyrics(
        trackName: 'Sweet Caroline',
        artistName: 'Neil Diamond',
        lines: const <LyricLine>[
          LyricLine(timestampMs: 0, text: shortLine),
          LyricLine(timestampMs: 2000, text: veryLongLine),
          LyricLine(timestampMs: 6000, text: nextLine),
        ],
      );

      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            streamExtractorProvider.overrideWithValue(fakeExtractor),
            lyricsRepositoryProvider.overrideWithValue(
              _FixedWordSyncedLyricsRepository(changingLyrics),
            ),
            appDatabaseProvider.overrideWithValue(testDb),
            karaokePlayerControllerProvider.overrideWithValue(player),
            settingsStorageProvider
                .overrideWithValue(MemorySettingsStorage()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const StageScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      await tester.tap(find.text('Sweet Caroline (Karaoke)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Minimize'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      final double shortHeight =
          tester.getRect(find.byType(LyricsOverlay)).height;
      final Rect shortNavRect =
          tester.getRect(find.byType(Navigator).last);

      // Advance to the very long line via the player position stream.
      player.value = player.value.copyWith(positionMs: 2500);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.byType(LyricsOverlay)).height,
        equals(shortHeight),
      );
      expect(
        tester.getRect(find.byType(Navigator).last),
        equals(shortNavRect),
      );

      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets(
        'fullscreen LyricsOverlay (docked: false) still wraps long lines at full 36sp / 24sp',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Stack(
              children: <Widget>[
                LyricsOverlay(
                  docked: false,
                  lyrics: buildLyrics(veryLongLine),
                  isLoading: false,
                  positionMs: 100,
                  isPlaying: false,
                  tempo: 1.0,
                  hudVisible: false,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final Text active = tester.widget<Text>(
        find.descendant(
          of: find.byType(LyricsOverlay),
          matching: find.text(veryLongLine),
        ),
      );
      final Text next = tester.widget<Text>(
        find.descendant(
          of: find.byType(LyricsOverlay),
          matching: find.text(nextLine),
        ),
      );
      expect(active.maxLines, equals(2));
      expect(active.style?.fontSize, equals(36.0));
      expect(next.style?.fontSize, equals(24.0));
    });
  });
}

class _NullLyricsRepository implements LyricsRepository {
  const _NullLyricsRepository();

  @override
  Future<SyncedLyrics?> fetchSyncedLyrics({
    required String videoId,
    required String title,
    String channelName = '',
    int durationSec = 0,
  }) async {
    return null;
  }
}

class _CompleterLyricsRepository implements LyricsRepository {
  const _CompleterLyricsRepository(this._completer);

  final Completer<SyncedLyrics?> _completer;

  @override
  Future<SyncedLyrics?> fetchSyncedLyrics({
    required String videoId,
    required String title,
    String channelName = '',
    int durationSec = 0,
  }) =>
      _completer.future;
}

class _FixedCaptionsRepository implements YouTubeCaptionsRepository {
  const _FixedCaptionsRepository(this._captions);

  final SyncedLyrics? _captions;

  @override
  Future<SyncedLyrics?> fetchCaptions({
    required List<SubtitleCandidate> subtitles,
    required String trackName,
    String artistName = '',
  }) async {
    return _captions;
  }
}

class _SubtitledFakeExtractor extends _WidgetFakeExtractor {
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
      subtitles: const <SubtitleCandidate>[
        SubtitleCandidate(
          url: 'https://www.youtube.com/api/timedtext?v=sync-1&lang=en',
          languageTag: 'en',
          displayLanguageName: 'English',
          extension: 'vtt',
          isAutoGenerated: false,
        ),
      ],
    );
  }
}

class _NoopLocalRemoteServer extends LocalRemoteServer {
  _NoopLocalRemoteServer({
    required super.extractor,
    required super.stageController,
    required super.readStageState,
  });

  @override
  Future<void> start({int? port}) async {}

  @override
  Future<void> stop() async {}

  @override
  Future<void> refreshLanIp() async {}
}

class _FixedWordSyncedLyricsRepository implements LyricsRepository {
  const _FixedWordSyncedLyricsRepository(this._lyrics);

  final SyncedLyrics _lyrics;

  @override
  Future<SyncedLyrics?> fetchSyncedLyrics({
    required String videoId,
    required String title,
    String channelName = '',
    int durationSec = 0,
  }) async {
    return _lyrics;
  }
}
