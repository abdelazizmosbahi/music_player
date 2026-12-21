import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/duration_formatter.dart';
import '../../services/tracklist_service.dart';

Color entryColor(int i) => HSLColor.fromAHSL(1, (200 + i * 137.508) % 360, 0.6, 0.58).toColor();

/// Mix / set files: the progress bar split into one colored block per
/// tracklist entry (sized by its length), with the current entry's name,
/// artists, "8 / 34" and time left. Shows [fallback] for normal songs.
class TracklistBar extends StatefulWidget {
  final String? songId;
  final Duration position;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Widget fallback;
  final bool light;
  const TracklistBar({
    super.key,
    required this.songId,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.fallback,
    this.light = false,
  });

  @override
  State<TracklistBar> createState() => _TracklistBarState();
}

class _TracklistBarState extends State<TracklistBar> {
  Duration? _drag;
  int _lastSnap = -1;

  Duration _at(Tracklist t, double x, double w) {
    final total = t.total.inMilliseconds;
    var ms = (x / w * total).clamp(0, total).round();
    // Snap to an entry's start when the finger is close to it.
    final near = 14 / w * total;
    for (final e in t.entries) {
      if ((e.start.inMilliseconds - ms).abs() < near) {
        ms = e.start.inMilliseconds;
        break;
      }
    }
    return Duration(milliseconds: ms);
  }

  void _move(Tracklist t, double x, double w) {
    final d = _at(t, x, w);
    final i = t.indexAt(d);
    if (i != _lastSnap) {
      _lastSnap = i;
      HapticFeedback.selectionClick();
    }
    setState(() => _drag = d);
  }

  void _end() {
    final d = _drag;
    setState(() => _drag = null);
    _lastSnap = -1;
    if (d != null) widget.onSeek(d);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Tracklist?>(
      valueListenable: TracklistService.instance.active,
      builder: (context, t, _) {
        if (t == null || t.songId != widget.songId) return widget.fallback;
        final pos = _drag ?? widget.position;
        final i = t.indexAt(pos);
        final e = t.entries[i];
        final left = t.endOf(i) - pos;
        final dim = widget.light ? Colors.white70 : AppTextStyles.bodySmallSecondary.color;
        return LayoutBuilder(builder: (context, box) {
          final w = box.maxWidth;
          final x = t.total.inMilliseconds <= 0 ? 0.0 : pos.inMilliseconds / t.total.inMilliseconds * w;
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Container(width: 4, height: 34, decoration: BoxDecoration(color: entryColor(i), borderRadius: BorderRadius.circular(2))),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(e.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.labelLarge.copyWith(color: Colors.white, fontWeight: FontWeight.w700)),
                  if (e.artists.isNotEmpty)
                    Text(e.artists.join(', '),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppTextStyles.bodySmall.copyWith(color: dim)),
                ]),
              ),
              const SizedBox(width: 8),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('${i + 1} / ${t.length}', style: AppTextStyles.labelLarge.copyWith(color: Colors.white)),
                Text('-${DurationFormatter.format(left)}', style: AppTextStyles.bodySmall.copyWith(color: dim)),
              ]),
            ]),
            const SizedBox(height: 10),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragStart: (d) => _move(t, d.localPosition.dx, w),
              onHorizontalDragUpdate: (d) => _move(t, d.localPosition.dx, w),
              onHorizontalDragEnd: (_) => _end(),
              onTapDown: (d) => _move(t, d.localPosition.dx, w),
              onTapUp: (_) => _end(),
              onTapCancel: () => setState(() => _drag = null),
              child: SizedBox(
                height: 28,
                width: w,
                child: Stack(clipBehavior: Clip.none, children: [
                  Positioned.fill(child: CustomPaint(painter: _BlocksPainter(t, pos, i))),
                  if (_drag != null)
                    Positioned(
                      bottom: 30,
                      left: (x - 90).clamp(0.0, w - 180),
                      width: 180,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.85),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: entryColor(i), width: 1.5),
                        ),
                        child: Text('${i + 1}. ${e.title}\n${DurationFormatter.format(pos)}',
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                      ),
                    ),
                ]),
              ),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(DurationFormatter.format(pos), style: AppTextStyles.bodySmall.copyWith(color: dim)),
              Text(DurationFormatter.format(t.total), style: AppTextStyles.bodySmall.copyWith(color: dim)),
            ]),
          ]);
        });
      },
    );
  }
}

class _BlocksPainter extends CustomPainter {
  final Tracklist t;
  final Duration pos;
  final int current;
  _BlocksPainter(this.t, this.pos, this.current);

  @override
  void paint(Canvas canvas, Size size) {
    final total = t.total.inMilliseconds.toDouble();
    if (total <= 0) return;
    final w = size.width;
    final cy = size.height / 2;
    final gap = t.length > 60 ? 1.0 : 2.0;
    for (var i = 0; i < t.length; i++) {
      final x0 = t.entries[i].start.inMilliseconds / total * w;
      final x1 = t.endOf(i).inMilliseconds / total * w - gap;
      if (x1 <= x0) continue;
      final now = i == current;
      final h = now ? 12.0 : 8.0;
      final c = entryColor(i).withValues(alpha: now ? 1 : (i < current ? 0.55 : 0.32));
      canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTRB(x0, cy - h / 2, x1, cy + h / 2), const Radius.circular(3)),
          Paint()..color = c);
    }
    final px = pos.inMilliseconds / total * w;
    canvas.drawCircle(Offset(px.clamp(0, w), cy), 7, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _BlocksPainter o) => o.pos != pos || o.current != current || !identical(o.t, t);
}
