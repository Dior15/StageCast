import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:stagecast/core/stage_theme.dart';
import 'package:stagecast/core/tv_focus_card.dart';
import 'package:stagecast/core/tv_ui_scale_box.dart';
import 'package:stagecast/data/db/app_database.dart';
import 'package:stagecast/data/lyrics/lrclib_client.dart';
import 'package:stagecast/data/youtube/stream_extractor.dart';
import 'package:stagecast/features/queue/queue_controller.dart';
import 'package:stagecast/features/queue/stage_drawer.dart';
import 'package:stagecast/features/settings/app_settings.dart';
import 'package:stagecast/features/settings/settings_controller.dart';
import 'package:stagecast/features/settings/settings_modal.dart';
import 'package:stagecast/features/settings/settings_storage.dart';
import 'package:stagecast/features/stage/lyrics_overlay.dart';
import 'package:stagecast/features/stage/stage_screen.dart';
import 'package:stagecast/features/stage/transition_banner.dart';
import 'package:stagecast/player/karaoke_player_controller.dart';
import 'package:stagecast/player/karaoke_video_surface.dart';
import 'package:stagecast/server/local_remote_server.dart';

class _FakeLyricsRepository implements LyricsRepository {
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
        LyricLine(timestampMs: 1000, text: 'Is this just fantasy?'),
      ],
    );
  }
}

class _FakeExtractor implements StreamExtractorRepository {
  @override
  Future<List<YoutubeTrack>> search(
    String query, {
    bool karaokeOnly = true,
    int limit = 20,
  }) async {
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

class _SpyLocalRemoteServer extends LocalRemoteServer {
  _SpyLocalRemoteServer({
    required super.extractor,
    required super.stageController,
    required super.readStageState,
    super.onInfoChanged,
  });

  int startCalls = 0;
  int stopCalls = 0;
  int? lastStartPort;

  @override
  Future<void> start({int? port}) async {
    startCalls++;
    lastStartPort = port;
    // Do not bind a real socket in widget tests.
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }

  @override
  Future<void> refreshLanIp() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel methodChannel =
      MethodChannel('test.stagecast.settings/player');
  const EventChannel eventChannel =
      EventChannel('test.stagecast.settings/player_events');
  const MethodChannel platformViewsChannel =
      MethodChannel('flutter/platform_views');

  late StreamController<dynamic> events;
  late _FakeExtractor fakeExtractor;
  late AppDatabase testDb;
  late KaraokePlayerController player;
  late MemorySettingsStorage storage;
  late _SpyLocalRemoteServer spyServer;

  void assertNoBlurOrOpacity() {
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    expect(find.byType(AnimatedOpacity), findsNothing);
  }

  Future<ProviderContainer> pumpStage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(fakeExtractor),
        lyricsRepositoryProvider.overrideWithValue(_FakeLyricsRepository()),
        appDatabaseProvider.overrideWithValue(testDb),
        karaokePlayerControllerProvider.overrideWithValue(player),
        settingsStorageProvider.overrideWithValue(storage),
        localRemoteServerProvider.overrideWith((Ref ref) {
          spyServer = _SpyLocalRemoteServer(
            extractor: ref.read(streamExtractorProvider),
            stageController: ref.read(stageControllerProvider.notifier),
            readStageState: () => ref.read(stageControllerProvider),
            onInfoChanged: (RemoteServerInfo info) {
              ref.read(remoteServerInfoProvider.notifier).update(info);
            },
          );
          return spyServer;
        }),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: StageTheme.midnightLounge.toThemeData(),
          home: const StageScreen(),
        ),
      ),
    );
    await tester.pump();
    return container;
  }

  setUp(() async {
    events = StreamController<dynamic>.broadcast();
    fakeExtractor = _FakeExtractor();
    testDb = AppDatabase.forTesting(NativeDatabase.memory());
    storage = MemorySettingsStorage();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (MethodCall call) async {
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

  testWidgets(
      'opens Settings from Idle top bar and from Side Drawer, closes with BACK',
      (WidgetTester tester) async {
    await pumpStage(tester);

    // Open from Idle top bar (icon-only button with no visible "Settings" text)
    expect(find.text('Settings'), findsNothing);
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();
    expect(find.byType(SettingsModal), findsOneWidget);
    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('Lyrics'), findsOneWidget);
    expect(find.text('Audio & DSP'), findsOneWidget);
    expect(find.text('Playback'), findsOneWidget);
    expect(find.text('Phone Remote'), findsOneWidget);
    expect(find.text('Data & About'), findsOneWidget);
    assertNoBlurOrOpacity();

    // Close with BACK
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(SettingsModal), findsNothing);

    // Open from Side Drawer header
    await tester.tap(find.text('Controls (0)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('Stage Controls'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(StageDrawer),
        matching: find.text('Settings'),
      ),
      findsNothing,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(StageDrawer),
        matching: find.byIcon(Icons.settings_rounded),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(SettingsModal), findsOneWidget);
    expect(find.text('Stage Controls'), findsNothing);
    assertNoBlurOrOpacity();
  });

  testWidgets('switches theme live across StageScreen with zero blur/Opacity',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();

    await tester.tap(find.text('Golden Stage'));
    await tester.pump();
    expect(
      container.read(appSettingsProvider).themeId,
      equals(StageThemeId.goldenStage),
    );
    expect(
      StageTheme.of(tester.element(find.byType(SettingsModal))).id,
      equals(StageThemeId.goldenStage),
    );
    assertNoBlurOrOpacity();

    await tester.tap(find.text('Daylight Studio'));
    await tester.pump();
    expect(
      container.read(appSettingsProvider).themeId,
      equals(StageThemeId.daylightStudio),
    );
    final StageTheme activeTheme =
        StageTheme.of(tester.element(find.byType(SettingsModal)));
    expect(activeTheme.brightness, equals(Brightness.light));
    expect(activeTheme.lyricsOverlayBg, equals(const Color(0xB3000000)));
    assertNoBlurOrOpacity();
  });

  testWidgets(
      'UI scale 0.85x and 1.20x render at 960x540 without overflow and keep KaraokeVideoSurface unscaled',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);
    final SettingsController settings =
        container.read(appSettingsProvider.notifier);

    // Check Idle stage at 0.85x and 1.20x.
    await settings.setUiScale(0.85);
    await tester.pump();
    expect(tester.takeException(), isNull);

    await settings.setUiScale(1.20);
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Check Settings modal at 1.20x.
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();

    // Start playback and confirm KaraokeVideoSurface is NOT inside TvUiScaleBox.
    await container.read(stageControllerProvider.notifier).playNow(
          const YoutubeTrack(
            videoId: 'yt-1',
            title: 'Bohemian Rhapsody (Karaoke)',
            channelName: 'Sing King',
            durationSec: 354,
            thumbnailUrl: 'https://example.invalid/thumb1.jpg',
          ),
        );
    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 12000,
      durationMs: 354000,
      videoWidth: 1920,
      videoHeight: 1080,
      isMergedStream: true,
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    expect(find.byType(KaraokeVideoSurface), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byType(KaraokeVideoSurface),
        matching: find.byType(TvUiScaleBox),
      ),
      findsNothing,
    );
    assertNoBlurOrOpacity();

    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('Lyrics text size scales LyricsOverlay font sizes',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);
    await container.read(appSettingsProvider.notifier).setLyricsTextScale(1.30);

    await container.read(stageControllerProvider.notifier).playNow(
          const YoutubeTrack(
            videoId: 'yt-1',
            title: 'Bohemian Rhapsody (Karaoke)',
            channelName: 'Sing King',
            durationSec: 354,
            thumbnailUrl: 'https://example.invalid/thumb1.jpg',
          ),
        );
    await container.read(stageControllerProvider.notifier).setLyricsEnabled(true);
    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 0,
      durationMs: 354000,
      lyricsActive: true,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(LyricsOverlay), findsOneWidget);
    final Text active = tester.widget<Text>(find.text('Is this the real life?'));
    final Text next = tester.widget<Text>(find.text('Is this just fantasy?'));
    expect(active.style?.fontSize, closeTo(36 * 1.30, 0.01));
    expect(next.style?.fontSize, closeTo(24 * 1.30, 0.01));

    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets(
      'toggling Phone Remote Web Server OFF/ON calls stop/start and hides/restores Idle Phone Remote hero',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();
    await tester.tap(find.text('Phone Remote'));
    await tester.pump();

    // Toggle OFF
    await tester.tap(find.text('Phone Remote Web Server'));
    await tester.pump();
    expect(container.read(appSettingsProvider).remoteServerEnabled, isFalse);
    expect(spyServer.stopCalls, equals(1));
    expect(find.text('Remote: OFF'), findsOneWidget);

    // Corner QR Badge (and 3 guest permission toggles) show disabled state while server is off.
    expect(container.read(appSettingsProvider).showCornerQrBadge, isTrue);
    expect(
      find.text('Off while Phone Remote Web Server is disabled.'),
      findsNWidgets(4),
    );
    await tester.ensureVisible(find.text('Corner QR Badge'));
    await tester.tap(find.text('Corner QR Badge'));
    await tester.pump();
    expect(container.read(appSettingsProvider).showCornerQrBadge, isTrue);

    // Verify Idle completely hides the Phone Remote / Solo TV hero card
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('idle_phone_remote_hero')),
      findsNothing,
    );
    expect(find.text('Phone Remote Off'), findsNothing);
    expect(find.text('SOLO TV MODE'), findsNothing);
    expect(find.text('Solo TV Mode'), findsNothing);
    expect(find.text('GUEST PHONE REMOTE'), findsNothing);
    expect(find.text('Scan with your phone to queue a song'), findsNothing);
    expect(find.byType(QrImageView), findsNothing);
    expect(find.text('KARAOKE SUGGESTIONS'), findsOneWidget);

    // Toggle back ON
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();
    await tester.tap(find.text('Phone Remote'));
    await tester.pump();
    await tester.tap(find.text('Phone Remote Web Server'));
    await tester.pump();
    expect(container.read(appSettingsProvider).remoteServerEnabled, isTrue);
    expect(spyServer.startCalls, equals(1));
    expect(spyServer.lastStartPort, equals(8080));
    expect(find.text('Remote: ON'), findsOneWidget);
    expect(
      find.text('Show compact QR code in top-right during playback.'),
      findsOneWidget,
    );
    expect(container.read(appSettingsProvider).showCornerQrBadge, isTrue);

    // Return to Idle and verify the Phone Remote hero is restored
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(
      find.byKey(const ValueKey<String>('idle_phone_remote_hero')),
      findsOneWidget,
    );
    expect(find.text('Scan with your phone to queue a song'), findsOneWidget);
  });

  testWidgets(
      'Smart Outro Auto-Skip OFF suppresses TransitionBanner and HUD Never keeps HUD visible',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);
    final SettingsController settings =
        container.read(appSettingsProvider.notifier);

    await settings.setSmartOutroSkipEnabled(false);
    await settings.setHudAutoHideSeconds(0);

    final StageController stage = container.read(stageControllerProvider.notifier);
    await stage.playNow(
      const YoutubeTrack(
        videoId: 'yt-1',
        title: 'Bohemian Rhapsody (Karaoke)',
        channelName: 'Sing King',
        durationSec: 200,
        thumbnailUrl: 'https://example.invalid/thumb1.jpg',
      ),
    );
    await stage.enqueue(
      const YoutubeTrack(
        videoId: 'yt-2',
        title: "Don't Stop Believin' (Karaoke)",
        channelName: 'Karafun',
        durationSec: 200,
        thumbnailUrl: 'https://example.invalid/thumb2.jpg',
      ),
    );
    player.value = const KaraokePlaybackState(
      status: KaraokePlaybackStatus.playing,
      isPlaying: true,
      positionMs: 175000,
      durationMs: 200000,
    );
    await tester.pump();

    // Past default 3s timeout, HUD stays visible because timeout is Never.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('Pause'), findsOneWidget);

    // Silence detection does not trigger TransitionBanner when disabled.
    events.add(const <String, Object?>{
      'event': 'onSilenceDetected',
      'dbfs': -55.0,
      'silentDurationMs': 4000,
      'positionMs': 185000,
      'durationMs': 200000,
    });
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    expect(find.byType(TransitionBanner), findsNothing);
  });

  testWidgets('Data & About clears singer history and resets settings',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);
    await testDb.saveSingerSongPref(
      singerName: 'Alex',
      videoId: 'yt-1',
      title: 'Bohemian Rhapsody',
      semitoneOffset: -2,
      tempoMultiplier: 0.95,
      vocalCutDefault: false,
    );
    expect(await testDb.getAllSingers(), isNotEmpty);

    await container.read(appSettingsProvider.notifier).setTheme(
          StageThemeId.neonClub,
        );
    await container.read(appSettingsProvider.notifier).setUiScale(1.20);

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();
    await tester.ensureVisible(find.text('Data & About'));
    await tester.tap(find.text('Data & About'));
    await tester.pump();

    // Clear Singer History
    await tester.ensureVisible(find.text('Clear Singer History & Key Memory'));
    await tester.tap(find.text('Clear Singer History & Key Memory'));
    await tester.pump();
    await tester.tap(find.text('Clear History'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    expect(await testDb.getAllSingers(), isEmpty);

    // Reset All Settings
    await tester.ensureVisible(find.text('Reset All Settings to Defaults'));
    await tester.tap(find.text('Reset All Settings to Defaults'));
    await tester.pump();
    await tester.tap(find.text('Reset').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(container.read(appSettingsProvider), equals(AppSettings.defaults));

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'Lyrics pane cycles Highlight, Background Contrast, Timing Offset, and Fallback without overflow at 1.20x UI scale',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);
    await container.read(appSettingsProvider.notifier).setUiScale(1.20);

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();
    await tester.tap(find.text('Lyrics'));
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('Lyrics Highlight'));
    await tester.pump();
    expect(find.text('Karaoke Sweep'), findsWidgets);

    final Finder styleIncrement = find
        .descendant(
          of: find.ancestor(
            of: find.text('Style'),
            matching: find.byWidgetPredicate(
              (Widget w) => w.runtimeType.toString() == 'TvStepperPill',
            ),
          ),
          matching: find.byIcon(Icons.chevron_right),
        );
    await tester.ensureVisible(styleIncrement);
    await tester.tap(styleIncrement);
    await tester.pump();
    expect(
      container.read(appSettingsProvider).lyricsHighlightMode,
      equals(LyricsHighlightMode.word),
    );
    expect(find.text('Word Highlight'), findsWidgets);

    await tester.tap(styleIncrement);
    await tester.pump();
    expect(
      container.read(appSettingsProvider).lyricsHighlightMode,
      equals(LyricsHighlightMode.line),
    );
    expect(find.text('Line Only'), findsWidgets);

    // Lyrics Timing Offset +100
    final Finder offsetInc = find.descendant(
      of: find.ancestor(
        of: find.text('Offset'),
        matching: find.byWidgetPredicate(
          (Widget w) => w.runtimeType.toString() == 'TvStepperPill',
        ),
      ),
      matching: find.text('+100'),
    );
    await tester.ensureVisible(offsetInc);
    await tester.tap(offsetInc);
    await tester.pump();
    expect(container.read(appSettingsProvider).lyricsTimingOffsetMs, equals(100));

    // Toggle Countdown Dots OFF
    await tester.ensureVisible(find.text('3-2-1 Countdown Dots'));
    await tester.tap(find.text('3-2-1 Countdown Dots'));
    await tester.pump();
    expect(container.read(appSettingsProvider).showLyricsCountdown, isFalse);

    expect(tester.takeException(), isNull);
    assertNoBlurOrOpacity();
  });

  testWidgets(
      'Settings cards scale unclipped at 1.0x and 0.85x UI scale and selected theme card has no top accent bar',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();

    for (final double scale in <double>[1.0, 0.85]) {
      await container.read(appSettingsProvider.notifier).setUiScale(scale);
      await tester.pump();

      // Switch to Appearance if needed and focus Midnight Lounge theme card.
      await tester.tap(find.text('Appearance'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));

      final Finder scrollFinder = find.byKey(
        const ValueKey<SettingsCategory>(SettingsCategory.appearance),
      );
      final RenderBox scrollBox = tester.renderObject<RenderBox>(scrollFinder);
      final Rect viewportRect = MatrixUtils.transformRect(
        scrollBox.getTransformTo(null),
        Offset.zero & scrollBox.size,
      );

      final Finder midnightCard = find.ancestor(
        of: find.text('Midnight Lounge'),
        matching: find.byType(TvFocusCard),
      );
      final RenderBox midnightBox = tester.renderObject<RenderBox>(
        find
            .descendant(
              of: midnightCard,
              matching: find.byType(Container),
            )
            .first,
      );
      final Rect midnightRect = MatrixUtils.transformRect(
        midnightBox.getTransformTo(null),
        Offset.zero & midnightBox.size,
      );

      expect(midnightRect.left, greaterThanOrEqualTo(viewportRect.left));
      expect(midnightRect.top, greaterThanOrEqualTo(viewportRect.top));
      expect(midnightRect.right, lessThanOrEqualTo(viewportRect.right));
      expect(midnightRect.bottom, lessThanOrEqualTo(viewportRect.bottom));

      // No interior Positioned accent bar on the selected theme card.
      expect(
        find.descendant(
          of: midnightCard,
          matching: find.byType(Positioned),
        ),
        findsNothing,
      );

      if (scale == 0.85) {
        // Also check full-width toggle card in Phone Remote at 0.85x scale.
        await tester.tap(find.text('Phone Remote'));
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        final Finder remoteScroll = find.byKey(
          const ValueKey<SettingsCategory>(SettingsCategory.remote),
        );
        final RenderBox remoteScrollBox =
            tester.renderObject<RenderBox>(remoteScroll);
        final Rect remoteViewportRect = MatrixUtils.transformRect(
          remoteScrollBox.getTransformTo(null),
          Offset.zero & remoteScrollBox.size,
        );

        final Finder toggleCard = find.ancestor(
          of: find.text('Phone Remote Web Server'),
          matching: find.byType(TvFocusCard),
        );
        final RenderBox toggleBox = tester.renderObject<RenderBox>(
          find
              .descendant(
                of: toggleCard,
                matching: find.byType(Container),
              )
              .first,
        );
        final Rect toggleRect = MatrixUtils.transformRect(
          toggleBox.getTransformTo(null),
          Offset.zero & toggleBox.size,
        );

        expect(toggleRect.left, greaterThanOrEqualTo(remoteViewportRect.left));
        expect(toggleRect.top, greaterThanOrEqualTo(remoteViewportRect.top));
        expect(
          toggleRect.right,
          lessThanOrEqualTo(remoteViewportRect.right),
        );
        expect(
          toggleRect.bottom,
          lessThanOrEqualTo(remoteViewportRect.bottom),
        );
      }
    }

    assertNoBlurOrOpacity();
  });

  testWidgets(
      'confirming a theme with D-pad keeps focus on the selected theme card and preserves SettingsModal',
      (WidgetTester tester) async {
    Future<void> verifyThemeFocusFlow(ProviderContainer container) async {
      void expectFocusInThemeCard(String label) {
        final Finder cardFinder = find.ancestor(
          of: find.text(label),
          matching: find.byType(TvFocusCard),
        );
        expect(cardFinder, findsOneWidget);
        final Element? focusedElement =
            FocusManager.instance.primaryFocus?.context as Element?;
        expect(focusedElement, isNotNull);
        expect(
          find.ancestor(
            of: find.byElementPredicate((Element e) => e == focusedElement),
            matching: cardFinder,
          ),
          findsOneWidget,
          reason: 'Expected D-pad focus to remain inside "$label" card',
        );
      }

      await tester.tap(find.byIcon(Icons.settings_rounded));
      await tester.pump();
      final Element modalElement = tester.element(find.byType(SettingsModal));

      // Appearance -> Midnight Lounge -> Golden Stage
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expectFocusInThemeCard('Midnight Lounge');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expectFocusInThemeCard('Golden Stage');

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(
        container.read(appSettingsProvider).themeId,
        equals(StageThemeId.goldenStage),
      );
      expect(
        StageTheme.of(tester.element(find.byType(SettingsModal))).id,
        equals(StageThemeId.goldenStage),
      );
      expect(
        identical(tester.element(find.byType(SettingsModal)), modalElement),
        isTrue,
      );
      expectFocusInThemeCard('Golden Stage');

      await tester.pump(const Duration(milliseconds: 300));
      expect(
        identical(tester.element(find.byType(SettingsModal)), modalElement),
        isTrue,
      );
      expectFocusInThemeCard('Golden Stage');

      // Golden Stage -> Daylight Studio
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expectFocusInThemeCard('Daylight Studio');

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(
        container.read(appSettingsProvider).themeId,
        equals(StageThemeId.daylightStudio),
      );
      expect(
        StageTheme.of(tester.element(find.byType(SettingsModal))).id,
        equals(StageThemeId.daylightStudio),
      );
      expect(
        identical(tester.element(find.byType(SettingsModal)), modalElement),
        isTrue,
      );
      expectFocusInThemeCard('Daylight Studio');

      await tester.pump(const Duration(milliseconds: 300));
      expect(
        identical(tester.element(find.byType(SettingsModal)), modalElement),
        isTrue,
      );
      expectFocusInThemeCard('Daylight Studio');

      // Daylight Studio -> Golden Stage -> Midnight Lounge
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expectFocusInThemeCard('Midnight Lounge');

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(
        container.read(appSettingsProvider).themeId,
        equals(StageThemeId.midnightLounge),
      );
      expect(
        StageTheme.of(tester.element(find.byType(SettingsModal))).id,
        equals(StageThemeId.midnightLounge),
      );
      expect(
        identical(tester.element(find.byType(SettingsModal)), modalElement),
        isTrue,
      );
      expectFocusInThemeCard('Midnight Lounge');

      await tester.pump(const Duration(milliseconds: 300));
      expect(
        identical(tester.element(find.byType(SettingsModal)), modalElement),
        isTrue,
      );
      expectFocusInThemeCard('Midnight Lounge');
      assertNoBlurOrOpacity();
    }

    // 1. Real StageCastApp path (Consumer-wrapped MaterialApp with reactive theme & Duration.zero)
    tester.view.physicalSize = const Size(960, 540);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ProviderContainer reactiveContainer = ProviderContainer(
      overrides: <Override>[
        streamExtractorProvider.overrideWithValue(fakeExtractor),
        lyricsRepositoryProvider.overrideWithValue(_FakeLyricsRepository()),
        appDatabaseProvider.overrideWithValue(testDb),
        karaokePlayerControllerProvider.overrideWithValue(player),
        settingsStorageProvider.overrideWithValue(storage),
        localRemoteServerProvider.overrideWith((Ref ref) {
          spyServer = _SpyLocalRemoteServer(
            extractor: ref.read(streamExtractorProvider),
            stageController: ref.read(stageControllerProvider.notifier),
            readStageState: () => ref.read(stageControllerProvider),
            onInfoChanged: (RemoteServerInfo info) {
              ref.read(remoteServerInfoProvider.notifier).update(info);
            },
          );
          return spyServer;
        }),
      ],
    );
    addTearDown(reactiveContainer.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: reactiveContainer,
        child: Consumer(
          builder: (BuildContext context, WidgetRef ref, Widget? child) {
            final AppSettings settings = ref.watch(appSettingsProvider);
            return MaterialApp(
              theme: settings.theme.toThemeData(),
              themeAnimationDuration: Duration.zero,
              home: const StageScreen(),
            );
          },
        ),
      ),
    );
    await tester.pump();
    await verifyThemeFocusFlow(reactiveContainer);

    // 2. Fixed-theme MaterialApp path (even when ancestor theme differs from StageTheme)
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    final ProviderContainer fixedContainer = await pumpStage(tester);
    await verifyThemeFocusFlow(fixedContainer);
  });

  testWidgets(
      'Audio & DSP pane adjusts Vocal Cut Selectivity, Bass Preservation, and Soundboard Volume, fits 1.20x scale, and resets',
      (WidgetTester tester) async {
    final List<MethodCall> calls = <MethodCall>[];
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
          'vocalBandGamma': 1.4,
        };
      }
      return null;
    });

    final ProviderContainer container = await pumpStage(tester);
    await container.read(appSettingsProvider.notifier).setUiScale(1.20);

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();
    await tester.tap(find.text('Audio & DSP'));
    await tester.pump();

    await tester.ensureVisible(find.text('Vocal Cut Selectivity'));
    await tester.pump();
    expect(find.text('1.4 Balanced'), findsWidgets);
    expect(tester.takeException(), isNull);
    assertNoBlurOrOpacity();

    final Finder bandStepper = find.ancestor(
      of: find.text('Band'),
      matching: find.byWidgetPredicate(
        (Widget w) => w.runtimeType.toString() == 'TvStepperPill',
      ),
    );
    final Finder decBtn = find.descendant(
      of: bandStepper,
      matching: find.text('-0.1'),
    );
    final Finder incBtn = find.descendant(
      of: bandStepper,
      matching: find.text('+0.1'),
    );

    await tester.ensureVisible(decBtn);
    await tester.tap(decBtn);
    await tester.pump();
    expect(container.read(appSettingsProvider).vocalBandGamma, equals(1.3));
    expect(find.text('1.3 Tight'), findsWidgets);
    expect(calls.last.method, equals('setVocalBandGamma'));
    expect(calls.last.arguments, equals(<String, Object?>{'gamma': 1.3}));

    await tester.tap(incBtn);
    await tester.tap(incBtn);
    await tester.pump();
    expect(container.read(appSettingsProvider).vocalBandGamma, equals(1.5));

    await tester.tap(incBtn);
    await tester.pump();
    expect(container.read(appSettingsProvider).vocalBandGamma, equals(1.6));
    expect(find.text('1.6 Gentle'), findsWidgets);

    // Bass Preservation -> 180 Hz
    final Finder bassInc = find.descendant(
      of: find.ancestor(
        of: find.text('Bass'),
        matching: find.byWidgetPredicate(
          (Widget w) => w.runtimeType.toString() == 'TvStepperPill',
        ),
      ),
      matching: find.byIcon(Icons.chevron_right),
    );
    await tester.ensureVisible(bassInc);
    await tester.tap(bassInc);
    await tester.pump();
    expect(container.read(appSettingsProvider).vocalBassKeepHz, equals(180));
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'setVocalBassKeepHz' &&
            c.arguments is Map &&
            (c.arguments as Map)['hz'] == 180,
      ),
      isTrue,
    );

    // Soundboard Volume -> 75%
    final Finder sfxDec = find.descendant(
      of: find.ancestor(
        of: find.text('SFX'),
        matching: find.byWidgetPredicate(
          (Widget w) => w.runtimeType.toString() == 'TvStepperPill',
        ),
      ),
      matching: find.byIcon(Icons.chevron_left),
    );
    await tester.ensureVisible(sfxDec);
    await tester.tap(sfxDec);
    await tester.pump();
    expect(container.read(appSettingsProvider).soundboardVolume, equals(0.75));
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'setSoundboardVolume' &&
            c.arguments is Map &&
            (c.arguments as Map)['volume'] == 0.75,
      ),
      isTrue,
    );

    // Reset All Settings restores defaults & syncs native player
    calls.clear();
    await tester.ensureVisible(find.text('Data & About'));
    await tester.tap(find.text('Data & About'));
    await tester.pump();
    await tester.ensureVisible(find.text('Reset All Settings to Defaults'));
    await tester.tap(find.text('Reset All Settings to Defaults'));
    await tester.pump();
    await tester.tap(find.text('Reset').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();

    expect(container.read(appSettingsProvider).vocalBandGamma, equals(1.4));
    expect(container.read(appSettingsProvider).vocalBassKeepHz, equals(130));
    expect(container.read(appSettingsProvider).soundboardVolume, equals(1.0));
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'setVocalBandGamma' &&
            c.arguments is Map &&
            (c.arguments as Map)['gamma'] == 1.4,
      ),
      isTrue,
    );
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'setVocalBassKeepHz' &&
            c.arguments is Map &&
            (c.arguments as Map)['hz'] == 130,
      ),
      isTrue,
    );
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'setSoundboardVolume' &&
            c.arguments is Map &&
            (c.arguments as Map)['volume'] == 1.0,
      ),
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'Playback, Phone Remote, and Data & About new controls work cleanly at 1.0x',
      (WidgetTester tester) async {
    final List<MethodCall> calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methodChannel, (MethodCall call) async {
      calls.add(call);
      return null;
    });

    final ProviderContainer container = await pumpStage(tester);
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();

    // Playback tab: Max Video Quality, Video Aspect Mode, Quick Key Step
    await tester.tap(find.text('Playback'));
    await tester.pump();
    expect(find.text('Max Video Quality'), findsOneWidget);
    final Finder qualityDec = find.descendant(
      of: find.ancestor(
        of: find.text('Cap'),
        matching: find.byWidgetPredicate(
          (Widget w) => w.runtimeType.toString() == 'TvStepperPill',
        ),
      ),
      matching: find.byIcon(Icons.chevron_left),
    );
    await tester.tap(qualityDec);
    await tester.pump();
    expect(container.read(appSettingsProvider).maxVideoHeight, equals(720));

    final Finder aspectInc = find.descendant(
      of: find.ancestor(
        of: find.text('Aspect'),
        matching: find.byWidgetPredicate(
          (Widget w) => w.runtimeType.toString() == 'TvStepperPill',
        ),
      ),
      matching: find.byIcon(Icons.chevron_right),
    );
    await tester.ensureVisible(aspectInc);
    await tester.tap(aspectInc);
    await tester.pump();
    expect(
      container.read(appSettingsProvider).videoResizeMode,
      equals(VideoResizeMode.fill),
    );
    expect(
      calls.any(
        (MethodCall c) =>
            c.method == 'setVideoResizeMode' &&
            c.arguments is Map &&
            (c.arguments as Map)['mode'] == 'fill',
      ),
      isTrue,
    );

    // Phone Remote tab: Guest permissions
    await tester.tap(find.text('Phone Remote'));
    await tester.pump();
    await tester.ensureVisible(find.text('Allow Guest Soundboard SFX'));
    await tester.tap(find.text('Allow Guest Soundboard SFX'));
    await tester.pump();
    expect(container.read(appSettingsProvider).allowGuestSfx, isFalse);

    // Data & About tab: Active Video Cap & Clear Cache
    await tester.tap(find.text('Data & About'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    expect(find.text('<= 720p @ 30fps'), findsOneWidget);
    await tester.tap(find.text('Clear Lyrics & Thumbnail Cache'));
    await tester.pump();
    expect(find.text('Cleared'), findsOneWidget);
    assertNoBlurOrOpacity();
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
      'Phone Remote Web Server toggles OFF and ON via D-pad OK after visiting stepper tabs',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();

    // Navigate down through Appearance -> Lyrics -> Audio & DSP -> Playback -> Phone Remote
    for (int i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        equals('SettingsCatRemote'));

    // Briefly visit Lyrics & Playback right panes so their steppers attach and dispose
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        equals('SettingsFirstPlayback'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        equals('SettingsCatPlayback'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        equals('SettingsFirstAudio'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        equals('SettingsFirstLyrics'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();

    // Move back down to Phone Remote and enter right pane
    for (int i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        equals('SettingsFirstRemote'));

    // Press OK (select) to toggle Web Server OFF
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(container.read(appSettingsProvider).remoteServerEnabled, isFalse);
    expect(spyServer.stopCalls, equals(1));
    expect(find.text('Remote: OFF'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        equals('SettingsFirstRemote'));

    // Press OK (enter) to toggle Web Server back ON
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(container.read(appSettingsProvider).remoteServerEnabled, isTrue);
    expect(spyServer.startCalls, equals(1));
    expect(spyServer.lastStartPort, equals(8080));
    expect(find.text('Remote: ON'), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel,
        equals('SettingsFirstRemote'));
    assertNoBlurOrOpacity();
  });

  testWidgets(
      'Appearance 2x2 theme grid keeps uniform card heights and navigates cleanly to/from every selected theme',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();

    String? focusedLabel() => FocusManager.instance.primaryFocus?.debugLabel;

    double cardHeightOf(String title) {
      final Finder card = find.ancestor(
        of: find.text(title),
        matching: find.byType(TvFocusCard),
      );
      return tester.getSize(card).height;
    }

    void expectUniformHeights() {
      final double hMidnight = cardHeightOf('Midnight Lounge');
      final double hGolden = cardHeightOf('Golden Stage');
      final double hNeon = cardHeightOf('Neon Club');
      final double hDaylight = cardHeightOf('Daylight Studio');
      expect(hGolden, closeTo(hMidnight, 0.01));
      expect(hNeon, closeTo(hMidnight, 0.01));
      expect(hDaylight, closeTo(hMidnight, 0.01));
    }

    // Visit Playback right pane first and return to Appearance to verify no stale stepper handler.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsFirstPlayback'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    for (int i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
    }
    expect(focusedLabel(), equals('SettingsCatAppearance'));

    // Enter theme grid
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(focusedLabel(), equals('SettingsThemeMidnight'));
    expectUniformHeights();

    // Select & test each theme by approaching from left/right/up/down
    Future<void> selectAndVerifyGrid(
      StageThemeId id,
      String nodeLabel,
    ) async {
      await container.read(appSettingsProvider.notifier).setTheme(id);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expectUniformHeights();

      // Test every edge transition around the 2x2 grid
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.tap(find.text('Appearance'));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(focusedLabel(), equals('SettingsThemeMidnight'));

      // Midnight -> right -> Golden -> left -> Midnight
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(focusedLabel(), equals('SettingsThemeGolden'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(focusedLabel(), equals('SettingsThemeMidnight'));

      // Midnight -> down -> Neon -> right -> Daylight -> left -> Neon
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(focusedLabel(), equals('SettingsThemeNeon'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(focusedLabel(), equals('SettingsThemeDaylight'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(focusedLabel(), equals('SettingsThemeNeon'));

      // Neon -> up -> Midnight -> right -> Golden -> down -> Daylight -> up -> Golden
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(focusedLabel(), equals('SettingsThemeMidnight'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(focusedLabel(), equals('SettingsThemeGolden'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(focusedLabel(), equals('SettingsThemeDaylight'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(focusedLabel(), equals('SettingsThemeGolden'));

      // Verify selected theme node itself can be confirmed and kept focused
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      if (nodeLabel == 'SettingsThemeGolden') {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      } else if (nodeLabel == 'SettingsThemeNeon') {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      } else if (nodeLabel == 'SettingsThemeDaylight') {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      await tester.pump();
      expect(focusedLabel(), equals(nodeLabel));
    }

    await selectAndVerifyGrid(
      StageThemeId.midnightLounge,
      'SettingsThemeMidnight',
    );
    await selectAndVerifyGrid(
      StageThemeId.goldenStage,
      'SettingsThemeGolden',
    );
    await selectAndVerifyGrid(
      StageThemeId.neonClub,
      'SettingsThemeNeon',
    );
    await selectAndVerifyGrid(
      StageThemeId.daylightStudio,
      'SettingsThemeDaylight',
    );
    assertNoBlurOrOpacity();
  });

  testWidgets(
      'submenu containment keeps LEFT/RIGHT inside right pane, UP exits only from top row, and BACK takes two steps',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpStage(tester);
    // Set a PIN so Lock Stage / Clear PIN row is rendered in Phone Remote.
    container.read(stageControllerProvider.notifier).enableHostLockWithPin('1234');
    container.read(stageControllerProvider.notifier).unlockHostWithPin('1234');

    String? focusedLabel() => FocusManager.instance.primaryFocus?.debugLabel;

    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pump();

    // 1. Appearance: LEFT on left-column theme stays put; RIGHT on right-column stays put;
    // UP from BOTH top-row cards returns to Appearance category; BACK returns to menu then closes.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsThemeMidnight'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsThemeMidnight'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsThemeGolden'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsThemeGolden'));

    // UP from Golden Stage (top-right) returns to Appearance side menu item
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsCatAppearance'));

    // Re-enter, move down to Neon Club, LEFT stays in place, UP goes to Midnight (not menu), UP exits to menu
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsThemeNeon'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsThemeNeon'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsThemeMidnight'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsCatAppearance'));

    // BACK from inside Appearance submenu returns to menu; Settings stays open
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(SettingsModal), findsOneWidget);
    expect(focusedLabel(), equals('SettingsCatAppearance'));

    // 2. Lyrics: UP from first stepper returns to Lyrics menu item; BACK from inside returns to menu
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsFirstLyrics'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsCatLyrics'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(
      LogicalKeyboardKey.goBack,
      physicalKey: PhysicalKeyboardKey.escape,
    );
    await tester.pump();
    expect(find.byType(SettingsModal), findsOneWidget);
    expect(focusedLabel(), equals('SettingsCatLyrics'));

    // 3. Phone Remote: LEFT on toggle stays put, Lock Stage <-> Clear PIN horizontal traversal works,
    // and BACK from inside returns to menu
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // Audio
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // Playback
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // Phone Remote
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsFirstRemote'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsFirstRemote'));

    // Scroll down to Lock Stage button inside Host PIN Lock card
    final Finder lockStageBtn = find.text('Lock Stage');
    await tester.ensureVisible(lockStageBtn);
    await tester.pump();
    final FocusNode lockNode = Focus.of(tester.element(lockStageBtn));
    lockNode.requestFocus();
    await tester.pump();
    expect(lockNode.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final FocusNode clearPinNode =
        Focus.of(tester.element(find.text('Clear PIN')));
    expect(clearPinNode.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(lockNode.hasPrimaryFocus, isTrue);

    // LEFT from Lock Stage stays inside submenu (does not jump to side menu)
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(lockNode.hasPrimaryFocus, isTrue);

    // BACK returns to Phone Remote category item
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(SettingsModal), findsOneWidget);
    expect(focusedLabel(), equals('SettingsCatRemote'));

    // 4. Data & About: second enabled control uses LEFT containment, UP/BACK return to Data & About
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsCatData'));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsFirstData'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(focusedLabel(), equals('SettingsFirstData'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedLabel(), isNot(equals('SettingsFirstData')));
    expect(focusedLabel(), isNot(equals('SettingsCatData')));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(focusedLabel(), isNot(equals('SettingsCatData')));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byType(SettingsModal), findsOneWidget);
    expect(focusedLabel(), equals('SettingsCatData'));

    // Second BACK closes SettingsModal
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(SettingsModal), findsNothing);
    assertNoBlurOrOpacity();
  });
}
