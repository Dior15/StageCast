import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'core/constants.dart';
import 'features/stage/player_spike_screen.dart';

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

class StageCastApp extends StatelessWidget {
  const StageCastApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'StageCast TV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: kStageBackground,
        colorScheme: const ColorScheme.dark(
          primary: kFocusCyan,
          secondary: kFocusCyan,
          surface: kHudSurfaceElevated,
        ),
      ),
      home: const PlayerSpikeScreen(),
    );
  }
}
