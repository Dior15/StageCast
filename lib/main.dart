import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'core/system_motion_scales.dart';
import 'core/tv_motion.dart';
import 'features/queue/queue_controller.dart';
import 'features/settings/app_settings.dart';
import 'features/settings/settings_controller.dart';
import 'features/stage/stage_screen.dart';
import 'server/local_remote_server.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Enforce bounded image cache for 2 GB RAM Google TV dongles.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 50 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 80;

  await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  try {
    await WakelockPlus.enable();
  } catch (_) {
    // Ignored in headless test environments where Wakelock isn't registered.
  }

  runApp(const ProviderScope(child: StageCastApp()));
}

class StageCastApp extends ConsumerStatefulWidget {
  const StageCastApp({super.key});

  @override
  ConsumerState<StageCastApp> createState() => _StageCastAppState();
}

class _StageCastAppState extends ConsumerState<StageCastApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    unawaited(ref.read(systemMotionScalesProvider.notifier).initialize());
    await ref.read(appSettingsProvider.notifier).hydrate();
    if (!mounted) return;
    final AppSettings settings = ref.read(appSettingsProvider);
    await ref
        .read(appSettingsProvider.notifier)
        .applyWakelock(settings.keepScreenAwake);
    await ref.read(stageControllerProvider.notifier).applySavedSettings(settings);
    await ref.read(stageControllerProvider.notifier).hydrateFromDatabase();
    if (settings.remoteServerEnabled) {
      await ref
          .read(localRemoteServerProvider)
          .start(port: settings.remoteServerPort);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(systemMotionScalesProvider.notifier).refresh());
      if (ref.read(appSettingsProvider).remoteServerEnabled) {
        unawaited(ref.read(localRemoteServerProvider).refreshLanIp());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppSettings settings = ref.watch(appSettingsProvider);
    final TvMotionScales systemScales = ref.watch(systemMotionScalesProvider);
    final TvMotionScales effectiveScales =
        settings.reduceAnimations ? TvMotionScales.disabled : systemScales;
    return MaterialApp(
      title: 'StageCast',
      debugShowCheckedModeBanner: false,
      theme: settings.theme.toThemeData(),
      themeAnimationDuration: Duration.zero,
      builder: (BuildContext context, Widget? child) {
        Widget current = child ?? const SizedBox.shrink();
        if (settings.reduceAnimations) {
          final MediaQueryData mq = MediaQuery.of(context);
          current = MediaQuery(
            data: mq.copyWith(disableAnimations: true),
            child: current,
          );
        }
        return TvMotionScope(
          scales: effectiveScales,
          child: current,
        );
      },
      home: const StageScreen(),
    );
  }
}
