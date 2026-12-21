import 'dart:async';
import 'package:flutter/material.dart';
import '../core/theme/app_colors.dart';
import 'alphabet_song_list.dart';

/// Shows [child] (the A–Z bar) while the list scrolls or the bar is being
/// used, and fades it out a moment after scrolling stops.
class AutoHideOnScroll extends StatefulWidget {
  final ScrollController controller;
  final Widget child;
  const AutoHideOnScroll({super.key, required this.controller, required this.child});

  @override
  State<AutoHideOnScroll> createState() => _AutoHideOnScrollState();
}

class _AutoHideOnScrollState extends State<AutoHideOnScroll> {
  bool _visible = false;
  bool _touching = false;
  Timer? _hide;
  double? _lastOffset;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(covariant AutoHideOnScroll old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onScroll);
      widget.controller.addListener(_onScroll);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onScroll);
    _hide?.cancel();
    super.dispose();
  }

  void _onScroll() {
    if (!widget.controller.hasClients) return;
    final o = widget.controller.offset;
    if (_lastOffset != null && (o - _lastOffset!).abs() < 1) return;
    _lastOffset = o;
    _show();
  }

  void _show() {
    if (!_visible && mounted) setState(() => _visible = true);
    _hide?.cancel();
    if (!_touching) _hide = Timer(const Duration(milliseconds: 1500), () {
      if (mounted && !_touching) setState(() => _visible = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: !_visible,
      child: AnimatedOpacity(
        opacity: _visible ? 1 : 0,
        duration: const Duration(milliseconds: 220),
        child: AnimatedSlide(
          offset: _visible ? Offset.zero : const Offset(0.6, 0),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          child: Listener(
            onPointerDown: (_) {
              _touching = true;
              _show();
            },
            onPointerUp: (_) {
              _touching = false;
              _show();
            },
            onPointerCancel: (_) {
              _touching = false;
              _show();
            },
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Wraps any scrolling list or grid of items (albums, artists…) with the A–Z
/// side bar. [itemLetters] has the letter of each item, in list order;
/// [columns] > 1 for grids. Tapping a letter jumps to its first item.
class LetterBarScope extends StatefulWidget {
  final List<String> itemLetters;
  final int columns;
  final double top;
  final double bottom;
  final Widget Function(BuildContext context, ScrollController controller) builder;
  const LetterBarScope({
    super.key,
    required this.itemLetters,
    required this.builder,
    this.columns = 1,
    this.top = 4,
    this.bottom = 140,
  });

  @override
  State<LetterBarScope> createState() => _LetterBarScopeState();
}

class _LetterBarScopeState extends State<LetterBarScope> {
  final _scroll = ScrollController();
  String? _drag;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  List<String> get _letters {
    final set = widget.itemLetters.toSet().toList()
      ..sort((a, b) => a == '#' ? -1 : (b == '#' ? 1 : a.compareTo(b)));
    return set;
  }

  int get _rows => (widget.itemLetters.length / widget.columns).ceil();

  void _jump(String l) {
    final i = widget.itemLetters.indexOf(l);
    if (i < 0 || !_scroll.hasClients || _rows == 0) return;
    final p = _scroll.position;
    final content = p.maxScrollExtent + p.viewportDimension;
    final y = (i ~/ widget.columns) / _rows * content;
    _scroll.jumpTo(y.clamp(0.0, p.maxScrollExtent));
  }

  String? _current() {
    if (!_scroll.hasClients || widget.itemLetters.isEmpty) return null;
    final p = _scroll.position;
    final content = p.maxScrollExtent + p.viewportDimension;
    if (content <= 0) return null;
    final row = (p.pixels / content * _rows).floor().clamp(0, _rows - 1);
    final i = (row * widget.columns).clamp(0, widget.itemLetters.length - 1);
    return widget.itemLetters[i];
  }

  @override
  Widget build(BuildContext context) {
    final letters = _letters;
    return Stack(
      children: [
        widget.builder(context, _scroll),
        if (letters.length > 1)
          Positioned(
            right: 2,
            top: widget.top,
            bottom: widget.bottom,
            child: AutoHideOnScroll(
              controller: _scroll,
              child: ListenableBuilder(
                listenable: _scroll,
                builder: (_, __) => AlphabetBar(
                  letters: letters,
                  active: _drag ?? _current(),
                  onLetter: (l) {
                    alphabetDial.value ? _drag = l : setState(() => _drag = l); // dial: no list rebuild per letter
                    _jump(l);
                  },
                  onEnd: () => alphabetDial.value ? _drag = null : setState(() => _drag = null),
                ),
              ),
            ),
          ),
        if (_drag != null && !alphabetDial.value)
          Center(
            child: Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(color: AppColors.accent.withValues(alpha: 0.92), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Text(_drag!,
                  style: const TextStyle(fontSize: 52, fontWeight: FontWeight.w800, color: Colors.black)),
            ),
          ),
      ],
    );
  }
}
