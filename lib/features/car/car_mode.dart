import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_colors.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../services/lock_screen_player_controller.dart';
import '../../services/native_bridge.dart';
import '../now_playing/player_styles.dart';

/// Car mode: huge buttons and title, swipe anywhere to skip, no menus,
/// lists or editing, screen kept on. Can open by itself when your car's
/// Bluetooth connects.
class CarMode {
  static const _ch = MethodChannel('localwave/native');
  static const _kCar = 'car_bt_name';
  static bool _open = false;

  static void start() {
    NativeBridge.setCallHandler((call) async {
      if (call.method != 'btAudioConnected') return;
      final name = (call.arguments as Map?)?['name'] as String?;
      if (name == null || _open || !AppFeatures.isOn(Feature.carMode)) return;
      final p = await SharedPreferences.getInstance();
      if (p.getString(_kCar) == name) open();
    });
  }

  static Future<List<String>> connected() async {
    try {
      return ((await _ch.invokeMethod<List>('btAudioDevices')) ?? const []).cast<String>();
    } catch (_) {
      return const [];
    }
  }

  static Future<String?> car() async => (await SharedPreferences.getInstance()).getString(_kCar);
  static Future<void> setCar(String? name) async {
    final p = await SharedPreferences.getInstance();
    name == null ? await p.remove(_kCar) : await p.setString(_kCar, name);
  }

  static void open([BuildContext? context]) {
    if (_open) return;
    final nav = context != null ? Navigator.of(context) : LockScreenPlayerController.navigatorKey.currentState;
    nav?.push(MaterialPageRoute<void>(builder: (_) => const CarModeScreen()));
  }
}

class CarModeScreen extends ConsumerStatefulWidget {
  const CarModeScreen({super.key});
  @override
  ConsumerState<CarModeScreen> createState() => _CarModeScreenState();
}

class _CarModeScreenState extends ConsumerState<CarModeScreen> {
  double _dx = 0;
  String? _car;
  List<String> _bt = const [];

  @override
  void initState() {
    super.initState();
    CarMode._open = true;
    NativeBridge.setKeepScreenOn(true);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _loadBt();
  }

  Future<void> _loadBt() async {
    final car = await CarMode.car();
    final bt = await CarMode.connected();
    if (!mounted) return;
    setState(() {
      _car = car;
      _bt = bt;
    });
  }

  @override
  void dispose() {
    CarMode._open = false;
    NativeBridge.setKeepScreenOn(false);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _skip(bool next) {
    HapticFeedback.mediumImpact();
    final a = ref.read(audioServiceProvider);
    next ? a.skipToNext() : a.skipToPrevious();
  }

  @override
  Widget build(BuildContext context) {
    final song = ref.watch(currentSongProvider).valueOrNull;
    final playing = ref.watch(isPlayingProvider).valueOrNull ?? false;
    final audio = ref.read(audioServiceProvider);
    final w = MediaQuery.of(context).size.width;

    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => _dx = 0,
        onHorizontalDragUpdate: (d) => _dx += d.delta.dx,
        onHorizontalDragEnd: (d) {
          final v = d.primaryVelocity ?? 0;
          if (_dx.abs() > w * 0.18 || v.abs() > 700) _skip(_dx < 0 || v < -700);
        },
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(children: [
              Row(children: [
                IconButton(
                  iconSize: 40,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                ),
                const Spacer(),
                const Icon(Icons.directions_car_rounded, color: Colors.white38, size: 30),
              ]),
              const Spacer(),
              if (song != null)
                PlayerArtwork(song: song, size: w * 0.5),
              const SizedBox(height: 28),
              Text(song?.title ?? 'Nothing playing',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w800, height: 1.1)),
              const SizedBox(height: 10),
              Text(song?.artist ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white60, fontSize: 26, fontWeight: FontWeight.w600)),
              const Spacer(),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                _BigButton(icon: Icons.skip_previous_rounded, size: w * 0.24, onTap: () => _skip(false)),
                _BigButton(
                  icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: w * 0.34,
                  filled: true,
                  onTap: () {
                    HapticFeedback.mediumImpact();
                    playing ? audio.pause() : audio.play();
                  },
                ),
                _BigButton(icon: Icons.skip_next_rounded, size: w * 0.24, onTap: () => _skip(true)),
              ]),
              const SizedBox(height: 20),
              const Text('Swipe anywhere to skip', style: TextStyle(color: Colors.white30, fontSize: 16)),
              const SizedBox(height: 8),
              _carRow(),
              const SizedBox(height: 8),
            ]),
          ),
        ),
      ),
    );
  }

  /// "Open by itself when <car> connects" — only offers what's connected now.
  Widget _carRow() {
    final now = _bt.isNotEmpty ? _bt.first : null;
    if (_car != null) {
      return TextButton.icon(
        onPressed: () async {
          await CarMode.setCar(null);
          _loadBt();
        },
        icon: const Icon(Icons.bluetooth_connected_rounded, color: AppColors.accent),
        label: Text('Opens by itself with "$_car" — tap to stop', style: const TextStyle(color: Colors.white54)),
      );
    }
    if (now == null) {
      return const Text('Connect your car\'s Bluetooth to open this by itself',
          style: TextStyle(color: Colors.white30, fontSize: 14));
    }
    return TextButton.icon(
      onPressed: () async {
        await CarMode.setCar(now);
        _loadBt();
      },
      icon: const Icon(Icons.bluetooth_rounded, color: AppColors.accent),
      label: Text('Open by itself when "$now" connects', style: const TextStyle(color: AppColors.accent)),
    );
  }
}

class _BigButton extends StatelessWidget {
  final IconData icon;
  final double size;
  final bool filled;
  final VoidCallback onTap;
  const _BigButton({required this.icon, required this.size, required this.onTap, this.filled = false});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? Colors.white : Colors.white10,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, size: size * 0.6, color: filled ? Colors.black : Colors.white),
        ),
      ),
    );
  }
}
