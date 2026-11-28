import 'package:flutter/material.dart';

/// Single-line text that slowly slides when it doesn't fit, instead of "…".
/// Short text is shown normally. Pauses at the start of each loop.
class MarqueeText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final TextAlign align;

  /// Scroll speed in logical pixels per second.
  final double speed;
  final Duration pause;
  final double gap;

  const MarqueeText(
    this.text, {
    super.key,
    this.style,
    this.align = TextAlign.start,
    this.speed = 30,
    this.pause = const Duration(milliseconds: 1800),
    this.gap = 48,
  });

  @override
  State<MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<MarqueeText> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  double _distance = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _configure(double textWidth) {
    final distance = textWidth + widget.gap;
    if (distance == _distance && _controller.isAnimating) return;
    _distance = distance;
    final scrollMs = (distance / widget.speed * 1000).round();
    _controller
      ..stop()
      ..duration = Duration(milliseconds: scrollMs + widget.pause.inMilliseconds)
      ..repeat();
  }

  @override
  void didUpdateWidget(covariant MarqueeText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) {
      _distance = 0;
      _controller.reset();
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style.merge(widget.style);
    return LayoutBuilder(builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(text: widget.text, style: style),
        maxLines: 1,
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      )..layout();
      final textWidth = painter.width;

      if (textWidth <= box.maxWidth) {
        if (_controller.isAnimating) _controller.stop();
        return Text(widget.text, style: style, maxLines: 1, textAlign: widget.align);
      }

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _configure(textWidth);
      });
      final pauseFraction = _controller.duration == null
          ? 0.0
          : widget.pause.inMilliseconds / _controller.duration!.inMilliseconds;

      return SizedBox(
        height: painter.height,
        width: box.maxWidth,
        child: ClipRect(
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              final t = _controller.value <= pauseFraction
                  ? 0.0
                  : (_controller.value - pauseFraction) / (1 - pauseFraction);
              return Transform.translate(
                offset: Offset(-t * (textWidth + widget.gap), 0),
                child: child,
              );
            },
            child: OverflowBox(
              alignment: Alignment.centerLeft,
              maxWidth: double.infinity,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.text, style: style, maxLines: 1, softWrap: false),
                  SizedBox(width: widget.gap),
                  // Second copy makes the loop seamless.
                  Text(widget.text, style: style, maxLines: 1, softWrap: false),
                ],
              ),
            ),
          ),
        ),
      );
    });
  }
}
