import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import 'lyrics_save_helper.dart';
import 'synced_lyrics_view.dart';

/// Shifts ALL lines earlier/later. The lyrics behind the sheet update live,
/// so you can match them to the singing before saving.
Future<void> showLyricsOffsetSheet(BuildContext context, Song song, LyricsData data) async {
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.card,
    barrierColor: Colors.black26, // keep the lyrics visible behind
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _OffsetSheet(song: song, data: data),
  );
}

class _OffsetSheet extends ConsumerStatefulWidget {
  final Song song;
  final LyricsData data;
  const _OffsetSheet({required this.song, required this.data});

  @override
  ConsumerState<_OffsetSheet> createState() => _OffsetSheetState();
}

class _OffsetSheetState extends ConsumerState<_OffsetSheet> {
  bool _saved = false;
  late final StateController<int> _preview;

  @override
  void initState() {
    super.initState();
    _preview = ref.read(lyricsTimingPreviewProvider.notifier);
  }

  @override
  void dispose() {
    // Closing without saving discards the preview.
    if (!_saved) {
      Future.microtask(() => _preview.state = 0);
    }
    super.dispose();
  }

  void _nudge(int ms) => _preview.state += ms;

  Future<void> _save() async {
    final offset = ref.read(lyricsTimingPreviewProvider);
    final shifted = widget.data.copyWith(lines: [
      for (final l in widget.data.lines)
        l.copyWith(
          timestamp: Duration(milliseconds: (l.timestampMs + offset).clamp(0, 1 << 31)),
        ),
    ]);
    _saved = true;
    final nav = Navigator.of(context);
    await saveLyricsWithFeedback(context, widget.song, shifted);
    _preview.state = 0;
    nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final offset = ref.watch(lyricsTimingPreviewProvider);
    final label = offset == 0
        ? 'No change'
        : '${offset > 0 ? 'Later' : 'Earlier'} by ${(offset.abs() / 1000).toStringAsFixed(2)}s';

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Adjust timing', style: AppTextStyles.headingSmall),
            const SizedBox(height: 4),
            Text(
              'Lyrics too early? Tap Later. Too late? Tap Earlier. '
              'The lyrics update live while the song plays.',
              style: AppTextStyles.bodySmallSecondary,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Text(label, style: AppTextStyles.headingMedium.copyWith(color: AppColors.accent)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                for (final ms in const [-1000, -250, 250, 1000])
                  ActionChip(
                    label: Text('${ms < 0 ? 'Earlier' : 'Later'} ${(ms.abs() / 1000).toStringAsFixed(ms.abs() < 1000 ? 2 : 0)}s'),
                    onPressed: () => _nudge(ms),
                    backgroundColor: AppColors.surface,
                    side: BorderSide.none,
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: offset == 0 ? null : () => _preview.state = 0,
                    child: const Text('Reset'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton(
                    onPressed: offset == 0 ? null : _save,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.black,
                    ),
                    child: const Text('Save'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
