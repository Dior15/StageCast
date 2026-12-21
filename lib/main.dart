import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'core/constants.dart';
import 'features/queue/queue_controller.dart';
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
    unawaited(ref.read(stageControllerProvider.notifier).hydrateFromDatabase());
    unawaited(ref.read(localRemoteServerProvider).start());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(localRemoteServerProvider).refreshLanIp());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'StageCast',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: kStageBackground,
        colorScheme: const ColorScheme.dark(
          primary: kFocusCyan,
          secondary: kFocusCyan,
          surface: kHudSurfaceElevated,
        ),
      ),
      home: const StageScreen(),
    );
  }
}
