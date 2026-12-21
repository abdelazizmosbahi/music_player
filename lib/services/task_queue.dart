import 'dart:async';
import 'package:flutter/material.dart';

/// Global messenger, so background tasks can report when their screen is gone.
final appMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// One background job: [total] steps, [done] so far, [failed] of them.
class BgTask {
  final String title;
  final int total;
  int done = 0;
  int failed = 0;
  String? firstError;
  bool cancelled = false;
  bool finished = false;
  BgTask(this.title, this.total);
}

/// App-level queue of long jobs (album edits, covers, deletes, moves, adds).
/// Jobs run one after another, so two jobs never write the same file at
/// once, and they don't depend on any screen staying open.
class TaskQueue extends ChangeNotifier {
  TaskQueue._();
  static final instance = TaskQueue._();

  final List<BgTask> _pending = [];
  BgTask? _current;
  Future<void> _chain = Future.value();

  BgTask? get current => _current;
  bool get busy => _current != null || _pending.isNotEmpty;
  int get waiting => _pending.length;

  /// Queues [work] for every item. [summary] builds the message shown when
  /// it ends (null: a default one). [onEnd] runs once at the end.
  BgTask run<T>(
    String title,
    List<T> items,
    Future<void> Function(T item) work, {
    String Function(BgTask t)? summary,
    FutureOr<void> Function(BgTask t)? onEnd,
  }) {
    final task = BgTask(title, items.length);
    _pending.add(task);
    notifyListeners();
    _chain = _chain.then((_) async {
      _pending.remove(task);
      _current = task;
      notifyListeners();
      var lastNotify = DateTime(0);
      for (final item in items) {
        if (task.cancelled) break;
        try {
          await work(item);
        } catch (e) {
          task.failed++;
          task.firstError ??= '$e';
        }
        task.done++;
        // At most ~10 redraws a second, however fast the steps are.
        final now = DateTime.now();
        if (now.difference(lastNotify).inMilliseconds > 100 || task.done == task.total) {
          lastNotify = now;
          notifyListeners();
        }
      }
      try {
        await onEnd?.call(task);
      } catch (_) {}
      task.finished = true;
      _current = null;
      notifyListeners();
      final msg = summary?.call(task) ??
          (task.cancelled
              ? '$title: stopped after ${task.done} of ${task.total}'
              : task.failed == 0
                  ? '$title: done'
                  : '$title: ${task.done - task.failed} of ${task.total} done (${task.firstError})');
      appMessengerKey.currentState?.showSnackBar(SnackBar(content: Text(msg)));
    });
    return task;
  }

  void cancel(BgTask t) {
    t.cancelled = true;
    _pending.remove(t);
    notifyListeners();
  }
}

/// Thin progress bar shown above the mini player while a job runs.
/// Tap it for details and Cancel.
class TaskProgressBar extends StatelessWidget {
  const TaskProgressBar({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: TaskQueue.instance,
      builder: (context, _) {
        final q = TaskQueue.instance;
        final t = q.current;
        if (t == null) return const SizedBox.shrink();
        final more = q.waiting > 0 ? ' · ${q.waiting} more waiting' : '';
        return GestureDetector(
          onTap: () => _details(context, t),
          child: Container(
            margin: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
            decoration: BoxDecoration(
              color: const Color(0xFF1E1E1E),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${t.title}… ${t.done} / ${t.total}$more',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.white70)),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: t.total == 0 ? null : t.done / t.total,
                    minHeight: 3,
                    color: const Color(0xFF1DB954),
                    backgroundColor: Colors.white12,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _details(BuildContext context, BgTask t) {
    showDialog<void>(
      context: context,
      builder: (d) => ListenableBuilder(
        listenable: TaskQueue.instance,
        builder: (_, __) => AlertDialog(
          title: Text(t.title),
          content: Text(t.finished
              ? 'Finished: ${t.done - t.failed} of ${t.total} done.'
              : '${t.done} of ${t.total} done${t.failed > 0 ? ', ${t.failed} failed' : ''}.\n\n'
                  'You can keep using LocalWave while this runs.'),
          actions: [
            if (!t.finished)
              TextButton(
                onPressed: () {
                  TaskQueue.instance.cancel(t);
                  Navigator.pop(d);
                },
                child: const Text('Cancel'),
              ),
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close')),
          ],
        ),
      ),
    );
  }
}
