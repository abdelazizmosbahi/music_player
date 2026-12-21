import '../moments/moments.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/lyric_line.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import 'lyric_text.dart';
import 'lyrics_save_helper.dart';

/// Tap-to-sync editor: play the song and tap the big button as each line starts.
class LyricsSyncScreen extends ConsumerStatefulWidget {
  final Song song;
  final LyricsData initial;
  const LyricsSyncScreen({super.key, required this.song, required this.initial});

  @override
  ConsumerState<LyricsSyncScreen> createState() => _LyricsSyncScreenState();
}

class _LyricsSyncScreenState extends ConsumerState<LyricsSyncScreen> {
  /// Typical human reaction delay compensated when tapping.
  static const _reaction = Duration(milliseconds: 150);

  late List<String> _texts;
  late List<Duration?> _stamps;
  int _cursor = 0;
  final _scroll = ScrollController();
  final List<GlobalKey> _keys = [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _texts = widget.initial.lines.map((l) => l.text).toList();
    _stamps = widget.initial.synced
        ? widget.initial.lines.map<Duration?>((l) => l.timestamp).toList()
        : List<Duration?>.filled(_texts.length, null, growable: true);
    _keys.addAll(List.generate(_texts.length, (_) => GlobalKey()));
    final firstEmpty = _stamps.indexWhere((s) => s == null);
    _cursor = firstEmpty < 0 ? 0 : firstEmpty;
    Moments.paused++; // seeks while syncing aren't "moments"
  }

  @override
  void dispose() {
    Moments.paused--;
    _scroll.dispose();
    super.dispose();
  }

  void _focus(int i) {
    if (i < 0 || i >= _keys.length) return;
    final ctx = _keys[i].currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx,
          alignment: 0.4, duration: const Duration(milliseconds: 250));
    }
  }

  void _tap() {
    if (_cursor >= _texts.length) return;
    var pos = ref.read(audioServiceProvider).position - _reaction;
    if (pos < Duration.zero) pos = Duration.zero;
    setState(() {
      _stamps[_cursor] = pos;
      _cursor++;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus(_cursor));
  }

  void _undo() {
    if (_cursor == 0) return;
    setState(() {
      _cursor--;
      _stamps[_cursor] = null;
    });
    final prev = _cursor > 0 ? _stamps[_cursor - 1] : null;
    ref.read(audioServiceProvider).seek(prev ?? Duration.zero);
    _focus(_cursor);
  }

  void _select(int i) {
    setState(() => _cursor = i);
    final s = _stamps[i];
    if (s != null) {
      final back = s - const Duration(seconds: 2);
      ref.read(audioServiceProvider).seek(back < Duration.zero ? Duration.zero : back);
    }
  }

  void _lineAction(int i, String action) {
    switch (action) {
      case 'edit':
        _editLine(i);
      case 'bgv':
        setState(() => _texts[i] = toggleBackgroundLine(_texts[i]));
      case 'above':
        _editLine(i, insert: true);
      case 'below':
        _editLine(i + 1, insert: true);
      case 'clear':
        setState(() => _stamps[i] = null);
      case 'delete':
        setState(() {
          _texts.removeAt(i);
          _stamps.removeAt(i);
          _keys.removeAt(i);
          if (_cursor > i) _cursor--;
          _cursor = _cursor.clamp(0, _texts.length);
        });
    }
  }

  /// Edits line [i], or inserts a new line at [i] when [insert] is true.
  Future<void> _editLine(int i, {bool insert = false}) async {
    final controller = TextEditingController(text: insert ? '' : _texts[i]);
    var bgv = !insert && isBackgroundLine(_texts[i]);
    if (bgv) controller.text = toggleBackgroundLine(_texts[i]);
    final result = await showDialog<String>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          backgroundColor: AppColors.card,
          title: Text(insert ? 'New line' : 'Edit line'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'Lyric line (empty = ♪ instrumental)'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: bgv,
                onChanged: (v) => setD(() => bgv = v ?? false),
                title: const Text('Background vocals'),
                subtitle: const Text('Shown smaller, in ( )'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final t = controller.text.trim();
                Navigator.pop(d, bgv && t.isNotEmpty ? '($t)' : t);
              },
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (insert) {
        _texts.insert(i, result);
        _stamps.insert(i, null);
        _keys.insert(i, GlobalKey());
        if (_cursor >= i && _cursor < _texts.length - 1 && _stamps[_cursor] != null) _cursor++;
      } else {
        _texts[i] = result;
      }
    });
  }

  void _nudge(int ms) {
    final i = _cursor < _texts.length ? _cursor : _texts.length - 1;
    final s = _stamps[i];
    if (s == null) return;
    var n = s + Duration(milliseconds: ms);
    if (n < Duration.zero) n = Duration.zero;
    setState(() => _stamps[i] = n);
  }

  Future<void> _save() async {
    if (_stamps.any((s) => s == null)) return;
    setState(() => _saving = true);
    final lines = [
      for (var i = 0; i < _texts.length; i++)
        LyricLine(timestamp: _stamps[i]!, text: _texts[i]),
    ]..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final data = LyricsData(lines: lines, synced: true, source: LyricsSource.appStorage);
    final res = await saveLyricsWithFeedback(context, widget.song, data);
    if (!mounted) return;
    setState(() => _saving = false);
    if (res != null) Navigator.of(context).pop();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final cs = (d.inMilliseconds.remainder(1000) ~/ 10).toString().padLeft(2, '0');
    return '$m:$s.$cs';
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(currentSongProvider).valueOrNull;
    final playing = ref.watch(isPlayingProvider).valueOrNull ?? false;
    final pos = ref.watch(playerPositionProvider).valueOrNull ?? Duration.zero;
    final audio = ref.read(audioServiceProvider);
    final wrongSong = current?.id != widget.song.id;
    final remaining = _stamps.where((s) => s == null).length;
    final selected = _cursor < _texts.length ? _cursor : _texts.length - 1;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Sync lyrics', style: AppTextStyles.headingSmall),
        actions: [
          TextButton(
            onPressed: remaining == 0 && !_saving ? _save : null,
            child: Text(
              remaining == 0 ? 'Save' : '$remaining left',
              style: TextStyle(
                color: remaining == 0 ? AppColors.accent : AppColors.textTertiary,
                fontSize: 16,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (wrongSong)
              Container(
                width: double.infinity,
                color: AppColors.warning.withOpacity(0.15),
                padding: const EdgeInsets.all(12),
                child: Text(
                  'Play "${widget.song.title}" to sync it.',
                  style: AppTextStyles.bodySmall.copyWith(color: AppColors.warning),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Tap the button exactly when each highlighted line starts. '
                  'Tap a line to re-do it from there.',
                  style: AppTextStyles.bodySmallSecondary,
                ),
              ),
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 120),
                itemCount: _texts.length + 1,
                itemBuilder: (_, i) {
                  if (i == _texts.length) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: OutlinedButton.icon(
                        onPressed: () => _editLine(i, insert: true),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('Add line'),
                      ),
                    );
                  }
                  final isCursor = i == _cursor;
                  final stamp = _stamps[i];
                  return InkWell(
                    key: _keys[i],
                    onTap: () => _select(i),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
                      decoration: BoxDecoration(
                        color: isCursor ? AppColors.accent.withOpacity(0.12) : null,
                        borderRadius: BorderRadius.circular(8),
                        border: isCursor ? Border.all(color: AppColors.accent, width: 1) : null,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 74,
                            child: Text(
                              stamp != null ? _fmt(stamp) : '--:--.--',
                              style: AppTextStyles.bodySmall.copyWith(
                                fontFamily: 'monospace',
                                color: stamp != null ? AppColors.accent : AppColors.textTertiary,
                              ),
                            ),
                          ),
                          Expanded(
                            child: DefaultTextStyle(
                              style: AppTextStyles.bodyLarge.copyWith(
                                fontWeight: isCursor ? FontWeight.w700 : FontWeight.w400,
                                color: isCursor
                                    ? AppColors.textPrimary
                                    : stamp != null
                                        ? AppColors.textSecondary
                                        : AppColors.textTertiary,
                              ),
                              child: LyricText(_texts[i]),
                            ),
                          ),
                          SizedBox(
                            width: 32,
                            height: 28,
                            child: PopupMenuButton<String>(
                              padding: EdgeInsets.zero,
                              iconSize: 20,
                              icon: const Icon(Icons.more_vert_rounded, color: AppColors.textTertiary),
                              color: AppColors.card,
                              onSelected: (v) => _lineAction(i, v),
                              itemBuilder: (_) => [
                                const PopupMenuItem(value: 'edit', child: Text('Edit text')),
                                PopupMenuItem(
                                  value: 'bgv',
                                  child: Text(isBackgroundLine(_texts[i])
                                      ? 'Not background vocals'
                                      : 'Mark as background vocals ( )'),
                                ),
                                const PopupMenuItem(value: 'above', child: Text('Insert line above')),
                                const PopupMenuItem(value: 'below', child: Text('Insert line below')),
                                const PopupMenuItem(value: 'clear', child: Text('Clear timing')),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Text('Delete line', style: TextStyle(color: AppColors.error)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            // Fine-tune the selected line.
            if (_texts.isNotEmpty && _stamps[selected] != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                // Wrap (not Row): label + 4 chips didn't fit on narrow screens.
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    Text('Adjust line ${selected + 1}:', style: AppTextStyles.bodySmallSecondary),
                    for (final ms in const [-500, -100, 100, 500])
                      Padding(
                        padding: EdgeInsets.zero,
                        child: ActionChip(
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          label: Text('${ms > 0 ? '+' : ''}${(ms / 1000).toStringAsFixed(1)}s'),
                          onPressed: () => _nudge(ms),
                          backgroundColor: AppColors.card,
                          side: BorderSide.none,
                        ),
                      ),
                  ],
                ),
              ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: Column(
                children: [
                  Text(_fmt(pos),
                      style: AppTextStyles.bodySmall.copyWith(
                          fontFamily: 'monospace', color: AppColors.textSecondary)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Undo last line',
                        onPressed: _cursor > 0 ? _undo : null,
                        icon: const Icon(Icons.undo_rounded),
                      ),
                      IconButton(
                        tooltip: 'Back 5s',
                        onPressed: () => audio.seekRelative(const Duration(seconds: -5)),
                        icon: const Icon(Icons.replay_5_rounded),
                      ),
                      IconButton(
                        onPressed: audio.togglePlayPause,
                        icon: Icon(playing ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded,
                            size: 40, color: AppColors.textPrimary),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 56,
                          child: FilledButton(
                            onPressed: !wrongSong && _cursor < _texts.length ? _tap : null,
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.accent,
                              foregroundColor: Colors.black,
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              _cursor < _texts.length ? 'TAP — line ${_cursor + 1}' : 'All lines synced',
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  TextButton.icon(
                    onPressed: wrongSong
                        ? null
                        : () {
                            audio.seek(Duration.zero);
                            audio.play();
                            setState(() => _cursor = 0);
                            _focus(0);
                          },
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('Start from the beginning'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
