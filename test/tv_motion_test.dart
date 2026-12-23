import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stagecast/core/system_motion_scales.dart';
import 'package:stagecast/core/tv_dialog.dart';
import 'package:stagecast/core/tv_motion.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TvMotionScales', () {
    test('resolve scales durations across 0x, 0.5x, 1x, 2x, 10x, negative, NaN',
        () {
      const Duration base = Duration(milliseconds: 200);

      expect(
        const TvMotionScales(window: 0.0).resolve(base, TvMotionScaleType.window),
        Duration.zero,
      );
      expect(
        const TvMotionScales(window: 0.5).resolve(base, TvMotionScaleType.window),
        const Duration(milliseconds: 100),
      );
      expect(
        const TvMotionScales(window: 1.0).resolve(base, TvMotionScaleType.window),
        const Duration(milliseconds: 200),
      );
      expect(
        const TvMotionScales(transition: 2.0)
            .resolve(base, TvMotionScaleType.transition),
        const Duration(milliseconds: 400),
      );
      expect(
        const TvMotionScales(animator: 10.0)
            .resolve(base, TvMotionScaleType.animator),
        const Duration(milliseconds: 2000),
      );
      expect(
        const TvMotionScales(animator: -1.0)
            .resolve(base, TvMotionScaleType.animator),
        Duration.zero,
      );
      expect(
        const TvMotionScales(animator: double.nan)
            .resolve(base, TvMotionScaleType.animator),
        Duration.zero,
      );
      expect(
        const TvMotionScales(window: 2.0)
            .resolve(Duration.zero, TvMotionScaleType.window),
        Duration.zero,
      );
    });

    test('formatSummary formats normal, mixed, off, and disabled states', () {
      expect(TvMotionScales.normal.formatSummary(), 'W 1x · T 1x · A 1x');
      expect(
        const TvMotionScales(window: 0.5, transition: 0.0, animator: 1.5)
            .formatSummary(),
        'W 0.5x · T Off · A 1.5x',
      );
      expect(TvMotionScales.disabled.formatSummary(), 'Disabled');
    });

    test('parseSystemMotionScales sanitizes values and marks fromSystem true',
        () {
      final TvMotionScales parsed = parseSystemMotionScales(<String, Object?>{
        'window': 0.5,
        'transition': -0.2,
        'animator': double.infinity,
      });
      expect(parsed.window, 0.5);
      expect(parsed.transition, 0.0);
      expect(parsed.animator, 1.0);
      expect(parsed.fromSystem, isTrue);
    });
  });

  group('tvMotionDuration and TvMotionScope', () {
    testWidgets('applies independent scales per category',
        (WidgetTester tester) async {
      late Duration windowDur;
      late Duration transitionDur;
      late Duration animatorDur;

      await tester.pumpWidget(
        const TvMotionScope(
          scales: TvMotionScales(
            window: 0.5,
            transition: 2.0,
            animator: 0.0,
            fromSystem: true,
          ),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: _DurationProbe(),
          ),
        ),
      );
      final BuildContext ctx = tester.element(find.byType(_DurationProbe));
      windowDur = tvMotionDuration(
        ctx,
        const Duration(milliseconds: 200),
        type: TvMotionScaleType.window,
      );
      transitionDur = tvMotionDuration(
        ctx,
        const Duration(milliseconds: 200),
        type: TvMotionScaleType.transition,
      );
      animatorDur = tvMotionDuration(
        ctx,
        const Duration(milliseconds: 200),
        type: TvMotionScaleType.animator,
      );

      expect(windowDur, const Duration(milliseconds: 100));
      expect(transitionDur, const Duration(milliseconds: 400));
      expect(animatorDur, Duration.zero);
    });

    testWidgets(
        'fromSystem scope ignores MediaQuery.disableAnimations so transition=0 does not disable window or animator',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: TvMotionScope(
            scales: TvMotionScales(
              window: 0.5,
              transition: 0.0,
              animator: 0.5,
              fromSystem: true,
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: _DurationProbe(),
            ),
          ),
        ),
      );
      final BuildContext ctx = tester.element(find.byType(_DurationProbe));
      expect(
        tvMotionDuration(
          ctx,
          const Duration(milliseconds: 200),
          type: TvMotionScaleType.window,
        ),
        const Duration(milliseconds: 100),
      );
      expect(
        tvMotionDuration(
          ctx,
          const Duration(milliseconds: 200),
          type: TvMotionScaleType.transition,
        ),
        Duration.zero,
      );
      expect(
        tvMotionDuration(
          ctx,
          const Duration(milliseconds: 200),
          type: TvMotionScaleType.animator,
        ),
        const Duration(milliseconds: 100),
      );
    });

    testWidgets(
        'non-system scope or absent scope still honors MediaQuery.disableAnimations',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: TvMotionScope(
            scales: TvMotionScales(
              window: 2.0,
              transition: 2.0,
              animator: 2.0,
              fromSystem: false,
            ),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: _DurationProbe(),
            ),
          ),
        ),
      );
      final BuildContext ctx = tester.element(find.byType(_DurationProbe));
      expect(
        tvMotionDuration(
          ctx,
          const Duration(milliseconds: 200),
          type: TvMotionScaleType.window,
        ),
        Duration.zero,
      );

      await tester.pumpWidget(
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: _DurationProbe(),
          ),
        ),
      );
      final BuildContext noScopeCtx =
          tester.element(find.byType(_DurationProbe));
      expect(
        tvMotionDuration(
          noScopeCtx,
          const Duration(milliseconds: 200),
          type: TvMotionScaleType.transition,
        ),
        Duration.zero,
      );
    });
  });

  group('SystemMotionScalesController', () {
    const MethodChannel methodChannel =
        MethodChannel('test.stagecast/system_motion');
    const EventChannel eventChannel =
        EventChannel('test.stagecast/system_motion_events');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(eventChannel, null);
    });

    test('reads getAnimationScales and applies live EventChannel updates',
        () async {
      StreamController<Object?>? eventController;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methodChannel, (MethodCall call) async {
        if (call.method == 'getAnimationScales') {
          return <String, double>{
            'window': 0.5,
            'transition': 0.5,
            'animator': 0.5,
          };
        }
        return null;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(
          onListen: (Object? args, MockStreamHandlerEventSink events) {
            eventController = StreamController<Object?>();
            eventController!.stream.listen(events.success);
          },
          onCancel: (Object? args) async {
            await eventController?.close();
            eventController = null;
          },
        ),
      );

      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          systemMotionScalesProvider.overrideWith(
            () => SystemMotionScalesController(
              methodChannel: methodChannel,
              eventChannel: eventChannel,
              isAndroidOverride: true,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(systemMotionScalesProvider), TvMotionScales.normal);

      await container.read(systemMotionScalesProvider.notifier).initialize();
      expect(
        container.read(systemMotionScalesProvider),
        const TvMotionScales(
          window: 0.5,
          transition: 0.5,
          animator: 0.5,
          fromSystem: true,
        ),
      );

      eventController!.add(<String, double>{
        'window': 0.0,
        'transition': 2.0,
        'animator': 1.5,
      });
      await Future<void>.delayed(Duration.zero);

      expect(
        container.read(systemMotionScalesProvider),
        const TvMotionScales(
          window: 0.0,
          transition: 2.0,
          animator: 1.5,
          fromSystem: true,
        ),
      );
    });

    test('falls back to normal scales when MissingPluginException is thrown',
        () async {
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          systemMotionScalesProvider.overrideWith(
            () => SystemMotionScalesController(
              methodChannel:
                  const MethodChannel('test.stagecast/missing_motion'),
              eventChannel:
                  const EventChannel('test.stagecast/missing_motion_events'),
              isAndroidOverride: true,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(systemMotionScalesProvider.notifier).initialize();
      expect(container.read(systemMotionScalesProvider), TvMotionScales.normal);
    });
  });

  group('Motion widgets honor category scales', () {
    testWidgets('TvAnimatedPresence scales duration and snaps at 0x',
        (WidgetTester tester) async {
      Future<void> pumpPresence({
        required bool visible,
        required TvMotionScales scales,
        TvMotionScaleType scaleType = TvMotionScaleType.transition,
      }) {
        return tester.pumpWidget(
          TvMotionScope(
            scales: scales,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: TvAnimatedPresence(
                visible: visible,
                enterDuration: const Duration(milliseconds: 200),
                exitDuration: const Duration(milliseconds: 200),
                scaleType: scaleType,
                transitionBuilder: (
                  BuildContext context,
                  Animation<double> animation,
                  Widget child,
                ) =>
                    SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0.0, 1.0),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
                child: const Text('Panel'),
              ),
            ),
          ),
        );
      }

      // 0x collapses exit instantly.
      await pumpPresence(visible: true, scales: TvMotionScales.disabled);
      await tester.pump();
      expect(find.text('Panel'), findsOneWidget);

      await pumpPresence(visible: false, scales: TvMotionScales.disabled);
      await tester.pump();
      expect(find.text('Panel'), findsNothing);

      // 2x doubles the 200ms exit to 400ms.
      const TvMotionScales twoX = TvMotionScales(
        window: 1.0,
        transition: 2.0,
        animator: 1.0,
        fromSystem: true,
      );
      await pumpPresence(visible: true, scales: twoX);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.text('Panel'), findsOneWidget);

      await pumpPresence(visible: false, scales: twoX);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      // Still exiting at 250ms because 2x makes exit 400ms.
      expect(find.text('Panel'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Panel'), findsNothing);
    });

    testWidgets('TvOneShotSlideScale completes immediately at 0x and scales at 2x',
        (WidgetTester tester) async {
      Offset currentOffset() {
        final SlideTransition transition =
            tester.widget<SlideTransition>(find.byType(SlideTransition));
        return transition.position.value;
      }

      await tester.pumpWidget(
        const TvMotionScope(
          scales: TvMotionScales(
            window: 1.0,
            transition: 0.0,
            animator: 1.0,
            fromSystem: true,
          ),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: TvOneShotSlideScale(
              triggerKey: 1,
              beginOffset: Offset(1.0, 0.0),
              duration: Duration(milliseconds: 200),
              child: Text('Tab'),
            ),
          ),
        ),
      );
      await tester.pumpWidget(
        const TvMotionScope(
          scales: TvMotionScales(
            window: 1.0,
            transition: 0.0,
            animator: 1.0,
            fromSystem: true,
          ),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: TvOneShotSlideScale(
              triggerKey: 2,
              beginOffset: Offset(1.0, 0.0),
              duration: Duration(milliseconds: 200),
              child: Text('Tab'),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(currentOffset(), Offset.zero);

      await tester.pumpWidget(
        const TvMotionScope(
          scales: TvMotionScales(
            window: 1.0,
            transition: 2.0,
            animator: 1.0,
            fromSystem: true,
          ),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: TvOneShotSlideScale(
              triggerKey: 3,
              beginOffset: Offset(1.0, 0.0),
              duration: Duration(milliseconds: 200),
              child: Text('Tab'),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      // Halfway through a 400ms (2x * 200ms) transition.
      expect(currentOffset().dx, greaterThan(0.0));
      await tester.pump(const Duration(milliseconds: 250));
      expect(currentOffset(), Offset.zero);
    });

    testWidgets('showTvDialog honors window scale independently of transition',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        TvMotionScope(
          scales: const TvMotionScales(
            window: 2.0,
            transition: 0.0,
            animator: 0.0,
            fromSystem: true,
          ),
          child: MaterialApp(
            home: Builder(
              builder: (BuildContext context) => ElevatedButton(
                onPressed: () {
                  unawaited(
                    showTvDialog<void>(
                      context: context,
                      builder: (_) => const Text('Dialog Body'),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(find.text('Dialog Body'), findsOneWidget);

      // Let the 2x enter transition (2 * 150ms = 300ms) complete before popping.
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Dialog Body'), findsOneWidget);

      // Dismiss and verify 2x window scale (2 * 115ms = 230ms) keeps it alive at 150ms.
      final NavigatorState nav =
          tester.state<NavigatorState>(find.byType(Navigator));
      nav.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('Dialog Body'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('Dialog Body'), findsNothing);
    });
  });
}

class _DurationProbe extends StatelessWidget {
  const _DurationProbe();

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
