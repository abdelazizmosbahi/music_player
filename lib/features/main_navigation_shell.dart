import '../services/ads.dart';
import '../providers/media_provider.dart';
import '../services/auto_rescan.dart';
import '../services/backup_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/back_dispatcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme/app_colors.dart';
import 'home/home_screen.dart';
import 'search/search_screen.dart';
import 'library/library_screen.dart';
import '../shared_widgets/mini_player.dart';

final currentIndexProvider = StateProvider<int>((ref) => 0);

class MainNavigationShell extends ConsumerStatefulWidget {
  const MainNavigationShell({super.key});

  @override
  ConsumerState<MainNavigationShell> createState() => _MainNavigationShellState();
}

class _MainNavigationShellState extends ConsumerState<MainNavigationShell> {
  late final List<Widget> _screens;
  DateTime? _lastBack;

  /// Back: a tab's own step first (select mode, folder up), then go to Home,
  /// then on Home a second press within 2 seconds exits the app.
  void _onBack() {
    if (BackDispatcher.dispatch()) return;
    final index = ref.read(currentIndexProvider);
    if (index != 0) {
      ref.read(currentIndexProvider.notifier).state = 0;
      return;
    }
    final now = DateTime.now();
    if (_lastBack != null && now.difference(_lastBack!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBack = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('Press back again to exit'),
        duration: Duration(seconds: 2),
      ));
  }

  @override
  void initState() {
    super.initState();
    // After a reinstall: offer to bring back the saved LocalWave data.
    AutoRescan.instance.firstScan.future.then((_) async {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted) return;
      await BackupService.offerRestoreIfNeeded(context);
      refreshNow();
    });
    _screens = const [
      HomeScreen(),
      SearchScreen(),
      LibraryScreen(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final currentIndex = ref.watch(currentIndexProvider);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
      body: Stack(
        children: [
          // Main content
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: _screens[currentIndex],
          ),

          // Mini player overlay
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: MiniPlayer(),
          ),
        ],
      ),
      bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
        // The one banner (Home / Search / Library only; none with Premium).
        const AdBanner(),
        NavigationBar(
        selectedIndex: currentIndex,
        onDestinationSelected: (index) {
          ref.read(currentIndexProvider.notifier).state = index;
          Ads.maybeFullScreen();
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.search_outlined),
            selectedIcon: Icon(Icons.search_rounded),
            label: 'Search',
          ),
          NavigationDestination(
            icon: Icon(Icons.library_music_outlined),
            selectedIcon: Icon(Icons.library_music_rounded),
            label: 'Library',
          ),
        ],
      ),
      ]),
    ),
    );
  }
}
