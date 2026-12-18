import 'package:flutter/material.dart';
import 'folder_browser.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text_styles.dart';
import '../data/models/song.dart';
import '../services/native_bridge.dart';
import '../services/song_file_actions.dart';

/// Opens the phone's file manager at the song's folder.
Future<void> openSongFolder(BuildContext context, String path) async {
  if (!await NativeBridge.openFolder(path) && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't open the file manager")));
  }
}

/// Pick a folder and move the song's file there. Returns the moved song.
Future<Song?> moveSongToFolder(BuildContext context, WidgetRef ref, Song song) async {
  final i = song.filePath.lastIndexOf('/');
  final from = i > 0 ? song.filePath.substring(0, i) : null;
  final folder = await pickFolder(context, start: from, fileName: song.filePath.split('/').last);
  if (folder == null || !context.mounted) return null;
  final messenger = ScaffoldMessenger.of(context);
  if (folder == from) {
    messenger.showSnackBar(const SnackBar(content: Text('The song is already in this folder')));
    return null;
  }
  try {
    final moved = await moveSongFile(ref, song, folder);
    messenger.showSnackBar(SnackBar(
      content: GestureDetector(
        onTap: messenger.hideCurrentSnackBar, // tap the message to close it
        child: Text('Moved to ${folder.replaceFirst('/storage/emulated/0', 'Internal storage')}'),
      ),
      persist: false,
      duration: const Duration(seconds: 4),
      action: SnackBarAction(label: 'Open', onPressed: () => NativeBridge.openFolder(moved.filePath)),
    ));
    return moved;
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text("Couldn't move: $e")));
    return null;
  }
}

/// Pick one folder and move every song in [songs] there (songs already in
/// it are skipped). Returns how many were moved.
Future<int> moveSongsToFolder(BuildContext context, WidgetRef ref, List<Song> songs) async {
  if (songs.isEmpty) return 0;
  if (songs.length == 1) return await moveSongToFolder(context, ref, songs.first) != null ? 1 : 0;
  String dir(Song s) {
    final i = s.filePath.lastIndexOf('/');
    return i > 0 ? s.filePath.substring(0, i) : '';
  }

  final folder = await pickFolder(context, start: dir(songs.first), fileName: '${songs.length} songs');
  if (folder == null || !context.mounted) return 0;
  final messenger = ScaffoldMessenger.of(context);
  final todo = songs.where((s) => dir(s) != folder).toList();
  if (todo.isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('These songs are already in this folder')));
    return 0;
  }
  final progress = ValueNotifier<int>(0);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: AppColors.card,
        content: ValueListenableBuilder<int>(
          valueListenable: progress,
          builder: (_, n, __) => Row(children: [
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(width: 18),
            Expanded(child: Text('Moving… $n / ${todo.length}')),
          ]),
        ),
      ),
    ),
  );
  var moved = 0;
  String? error;
  for (final s in todo) {
    try {
      await moveSongFile(ref, s, folder);
      moved++;
    } catch (e) {
      error ??= '$e';
    }
    progress.value++;
  }
  if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  final where = folder.replaceFirst('/storage/emulated/0', 'Internal storage');
  messenger.showSnackBar(SnackBar(
    content: Text(error == null
        ? 'Moved $moved ${moved == 1 ? 'song' : 'songs'} to $where'
        : 'Moved $moved of ${todo.length}. $error'),
    duration: const Duration(seconds: 4),
    action: SnackBarAction(label: 'Open', onPressed: () => NativeBridge.openFolder('$folder/x')),
  ));
  return moved;
}

/// The song's file in the Edit Song Info sheet: collapsed to one line (and
/// folded away while you type in the other fields); open it to see the
/// folder, open it in the file manager, or rename the file. Renaming is
/// locked until you tap the pencil, so it can't happen by accident.
class SongFileSection extends ConsumerStatefulWidget {
  final Song song;
  final ValueChanged<Song> onRenamed;
  const SongFileSection({super.key, required this.song, required this.onRenamed});

  @override
  ConsumerState<SongFileSection> createState() => _SongFileSectionState();
}

class _SongFileSectionState extends ConsumerState<SongFileSection> {
  bool _expanded = false;
  bool _editing = false;
  bool _busy = false;
  late final TextEditingController _name = TextEditingController(text: fileBaseName(widget.song.filePath));
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _lock() {
    _focus.unfocus();
    setState(() {
      _editing = false;
      _name.text = fileBaseName(widget.song.filePath);
    });
  }

  Future<void> _rename() async {
    setState(() => _busy = true);
    try {
      final updated = await renameSongFile(ref, widget.song, _name.text);
      _focus.unfocus();
      if (!mounted) return;
      setState(() {
        _editing = false;
        _name.text = fileBaseName(updated.filePath);
      });
      widget.onRenamed(updated);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File renamed to ${updated.filePath.split('/').last}')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Couldn't rename: $e")));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.song.filePath;
    final i = path.lastIndexOf('/');
    final folder = i > 0 ? path.substring(0, i).replaceFirst('/storage/emulated/0', 'Internal storage') : '';
    final fileName = i >= 0 ? path.substring(i + 1) : path;
    // Typing in another field (keyboard up, this field not focused): fold away.
    final typingElsewhere = MediaQuery.viewInsetsOf(context).bottom > 0 && !_focus.hasFocus;
    final open = _expanded && !typingElsewhere;
    final s = widget.song;
    final suggestion = '${s.artist} - ${s.title}'.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ');

    return Container(
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(10)),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _expanded = !open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              child: Row(
                children: [
                  const Icon(Icons.insert_drive_file_rounded, color: AppColors.accent, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(fileName,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: AppTextStyles.bodyMedium),
                  ),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: const Icon(Icons.expand_more_rounded, color: AppColors.textSecondary),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 200),
            crossFadeState: open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.folder_rounded, size: 16, color: AppColors.textSecondary),
                      const SizedBox(width: 6),
                      Expanded(child: Text(folder, style: AppTextStyles.bodySmallSecondary)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => openSongFolder(context, path),
                        icon: const Icon(Icons.folder_open_rounded, size: 18),
                        label: const Text('Open file location'),
                      ),
                      OutlinedButton.icon(
                        onPressed: _busy
                            ? null
                            : () async {
                                setState(() => _busy = true);
                                final moved = await moveSongToFolder(context, ref, widget.song);
                                if (!mounted) return;
                                setState(() => _busy = false);
                                if (moved != null) widget.onRenamed(moved);
                              },
                        icon: const Icon(Icons.drive_file_move_rounded, size: 18),
                        label: const Text('Move to folder'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text('File name', style: AppTextStyles.bodySmallSecondary),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _name,
                          focusNode: _focus,
                          enabled: _editing && !_busy,
                          style: AppTextStyles.bodyMedium.copyWith(
                              color: _editing ? AppColors.textPrimary : AppColors.textSecondary),
                          decoration: InputDecoration(
                            isDense: true,
                            filled: true,
                            fillColor: _editing ? AppColors.card : AppColors.surface,
                            suffixText: fileExtension(path),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: _editing ? AppColors.accent : AppColors.textTertiary),
                            ),
                            disabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: const BorderSide(color: AppColors.textTertiary),
                            ),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: _editing ? 'Cancel' : 'Unlock to rename the file',
                        icon: Icon(_editing ? Icons.close_rounded : Icons.lock_rounded,
                            color: _editing ? AppColors.textSecondary : AppColors.accent),
                        onPressed: _busy
                            ? null
                            : () {
                                if (_editing) {
                                  _lock();
                                } else {
                                  setState(() => _editing = true);
                                  _focus.requestFocus();
                                }
                              },
                      ),
                    ],
                  ),
                  if (!_editing)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('Locked. Tap the lock to rename the file on your phone.',
                          style: AppTextStyles.bodySmallSecondary.copyWith(color: AppColors.textTertiary)),
                    )
                  else ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        ActionChip(
                          avatar: const Icon(Icons.auto_fix_high_rounded, size: 16),
                          label: Text(suggestion, maxLines: 1, overflow: TextOverflow.ellipsis),
                          onPressed: () => _name.text = suggestion.replaceAll(RegExp(r'\s+'), ' ').trim(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(backgroundColor: AppColors.accent, foregroundColor: Colors.black),
                        onPressed: _busy ? null : _rename,
                        icon: _busy
                            ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.drive_file_rename_outline_rounded),
                        label: const Text('Save new file name'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
