import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_colors.dart';
import '../../services/app_features.dart';
import '../../services/lock_screen_player_controller.dart';
import 'collection.dart';
import 'tracker_screen.dart';

/// A small tab on the right edge of every page: Collection or Tracker in
/// one tap, from anywhere. Drag it up or down out of the way (kept).
class QuickCollectionButton extends ConsumerStatefulWidget {
  final Widget child;
  const QuickCollectionButton({super.key, required this.child});

  @override
  ConsumerState<QuickCollectionButton> createState() => _QuickCollectionButtonState();
}

class _QuickCollectionButtonState extends ConsumerState<QuickCollectionButton> {
  static const _key = 'quick_collection_y';
  double _y = 0.62; // of the screen height
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _y = p.getDouble(_key) ?? _y;
        _ready = true;
      });
    });
  }

  void _open(Widget screen) {
    final nav = LockScreenPlayerController.navigatorKey.currentState;
    nav?.push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  Future<void> _menu() async {
    final ctx = LockScreenPlayerController.navigatorKey.currentContext;
    if (ctx == null) return;
    final pick = await showModalBottomSheet<int>(
      context: ctx,
      backgroundColor: AppColors.surface,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.fact_check_rounded, color: AppColors.accent),
            title: const Text('Collection'),
            subtitle: const Text('Your eras: what you have and what is missing'),
            onTap: () => Navigator.pop(c, 0),
          ),
          ListTile(
            leading: const Icon(Icons.table_rows_rounded, color: AppColors.accent),
            title: const Text('Tracker'),
            subtitle: const Text('Every known song: leaked, missing, not leaked yet'),
            onTap: () => Navigator.pop(c, 1),
          ),
        ]),
      ),
    );
    if (pick == 0) _open(const CollectionScreen());
    if (pick == 1) _open(const TrackerScreen());
  }

  @override
  Widget build(BuildContext context) {
    final on = ref.watch(featureProvider(Feature.collection)) && ref.watch(featureProvider(Feature.quickCollection));
    if (!on || !_ready) return widget.child;
    final h = MediaQuery.sizeOf(context).height;
    return Stack(children: [
      widget.child,
      Positioned(
        right: 0,
        top: (_y * h).clamp(80.0, h - 160),
        child: GestureDetector(
          onTap: _menu,
          onLongPress: () => _open(const TrackerScreen()),
          onVerticalDragUpdate: (d) => setState(() => _y = ((_y * h + d.delta.dy) / h).clamp(0.1, 0.85)),
          onVerticalDragEnd: (_) => SharedPreferences.getInstance().then((p) => p.setDouble(_key, _y)),
          child: Semantics(
            button: true,
            label: 'Collection and tracker',
            child: Container(
              width: 30,
              height: 52,
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.85),
                borderRadius: const BorderRadius.horizontal(left: Radius.circular(16)),
                boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 6)],
              ),
              child: const Icon(Icons.fact_check_rounded, size: 18, color: Colors.black),
            ),
          ),
        ),
      ),
    ]);
  }
}
