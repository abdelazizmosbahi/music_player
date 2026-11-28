import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/lyric_line.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import 'lyrics_save_helper.dart';
import 'lyrics_sync_screen.dart';

/// Raw text editor for lyrics (plain text or LRC).
class LyricsEditorScreen extends ConsumerStatefulWidget {
  final Song song;
  final LyricsData initial;
  const LyricsEditorScreen({super.key, required this.song, required this.initial});

  @override
  ConsumerState<LyricsEditorScreen> createState() => _LyricsEditorScreenState();
}

class _LyricsEditorScreenState extends ConsumerState<LyricsEditorScreen> {
  late final TextEditingController _text;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.initial.toText());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  LyricsData get _parsed => LyricsData.fromText(_text.text, LyricsSource.appStorage);

  /// Inserts / replaces the timestamp at the start of the line under the cursor
  /// with the current playback position.
  void _stampCurrentLine() {
    final pos = ref.read(audioServiceProvider).position;
    final stamp = LyricLine(timestamp: pos, text: '').formattedTimestamp;
    final value = _text.value;
    final text = value.text;
    final caret = value.selection.baseOffset.clamp(0, text.length);
    final lineStart = text.lastIndexOf('\n', caret == 0 ? 0 : caret - 1) + 1;
    var lineEnd = text.indexOf('\n', caret);
    if (lineEnd < 0) lineEnd = text.length;

    final line = text.substring(lineStart, lineEnd)
        .replaceFirst(RegExp(r'^\s*(\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\])+'), '');
    final newLine = '$stamp$line';
    final newText = text.replaceRange(lineStart, lineEnd, newLine);
    // Move the caret to the next line so you can keep tapping.
    var next = newText.indexOf('\n', lineStart);
    next = next < 0 ? newText.length : next + 1;
    _text.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: next),
    );
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final res = await saveLyricsWithFeedback(context, widget.song, _parsed);
    if (!mounted) return;
    setState(() => _saving = false);
    if (res != null) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isCurrent = ref.watch(currentSongProvider).valueOrNull?.id == widget.song.id;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Edit lyrics', style: AppTextStyles.headingSmall),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.accent))
                : const Text('Save', style: TextStyle(color: AppColors.accent, fontSize: 16)),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                'Paste plain lyrics or LRC ([mm:ss.xx] text). '
                'Use "Sync timing" to time each line while the song plays.',
                style: AppTextStyles.bodySmallSecondary,
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _text,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  keyboardType: TextInputType.multiline,
                  style: AppTextStyles.bodyMedium.copyWith(
                      color: AppColors.textPrimary, fontFamily: 'monospace', height: 1.5),
                  decoration: InputDecoration(
                    hintText: 'Lyrics for "${widget.song.title}"…',
                    filled: true,
                    fillColor: AppColors.card,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  if (isCurrent)
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _stampCurrentLine,
                        icon: const Icon(Icons.more_time_rounded, size: 18),
                        label: const Text('Stamp line'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textPrimary,
                          side: const BorderSide(color: AppColors.textTertiary),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                  if (isCurrent) const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () {
                        final data = _parsed;
                        if (data.isEmpty) return;
                        Navigator.of(context).pushReplacement(MaterialPageRoute(
                          builder: (_) => LyricsSyncScreen(song: widget.song, initial: data),
                        ));
                      },
                      icon: const Icon(Icons.timer_rounded, size: 18),
                      label: const Text('Sync timing'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.accent,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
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
