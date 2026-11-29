import 'package:flutter/widgets.dart';

/// One place that decides what the Back button does on the main screen.
///
/// Parts of a tab that have their own "back" step (leave selection mode, go up
/// a folder) register a handler; the most recent visible one gets the first
/// chance. If none handles it, the main shell goes back to Home, then exits on
/// a second press.
class BackDispatcher {
  BackDispatcher._();
  static final List<_Entry> _entries = [];

  /// [handle] returns true if it consumed the Back press. [context] is used to
  /// skip handlers on tabs that aren't visible right now.
  static Object register(BuildContext context, bool Function() handle) {
    final e = _Entry(context, handle);
    _entries.add(e);
    return e;
  }

  static void unregister(Object token) => _entries.remove(token);

  static bool dispatch() {
    for (final e in _entries.reversed.toList()) {
      final ctx = e.context;
      if (!ctx.mounted) continue;
      // Hidden tabs (TabBarView / IndexedStack) have tickers disabled.
      if (!TickerMode.valuesOf(ctx).enabled) continue;
      if (e.handle()) return true;
    }
    return false;
  }
}

class _Entry {
  final BuildContext context;
  final bool Function() handle;
  _Entry(this.context, this.handle);
}
