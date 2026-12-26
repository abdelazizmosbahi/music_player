import 'features/collection/quick_access.dart';
import 'services/task_queue.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/theme/app_theme.dart';
import 'features/main_navigation_shell.dart';
import 'features/permission_gate.dart';
import 'services/lock_screen_player_controller.dart';

class LocalWaveApp extends ConsumerStatefulWidget {
  const LocalWaveApp({super.key});

  @override
  ConsumerState<LocalWaveApp> createState() => _LocalWaveAppState();
}

class _LocalWaveAppState extends ConsumerState<LocalWaveApp> {
  bool _showSplash = true;

  @override
  void initState() {
    super.initState();
    // Dismiss splash as soon as first frame renders
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _showSplash = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LocalWave Player',
      navigatorKey: LockScreenPlayerController.navigatorKey,
      scaffoldMessengerKey: appMessengerKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      // Collection / tracker in one tap from any page.
      builder: (context, child) => _showSplash || child == null ? (child ?? const SizedBox()) : QuickCollectionButton(child: child),
      home: _showSplash ? const _SplashScreen() : const PermissionGate(
        child: MainNavigationShell(),
      ),
    );
  }
}

class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFF121212),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.music_note_rounded, color: Color(0xFF8A5CF6), size: 80),
            SizedBox(height: 16),
            Text('LocalWave Player', style: TextStyle(
              color: Colors.white, fontSize: 32, fontWeight: FontWeight.w700,
            )),
            SizedBox(height: 8),
            Text('Your music, your way', style: TextStyle(
              color: Color(0xFF727272), fontSize: 14,
            )),
          ],
        ),
      ),
    );
  }
}
