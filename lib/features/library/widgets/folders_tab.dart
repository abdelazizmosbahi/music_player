import 'package:flutter/material.dart';
import '../../../core/utils/plural.dart';
import '../../../services/app_features.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../data/models/song.dart';
import '../../../providers/media_provider.dart';
import '../../../shared_widgets/song_tile.dart';
import '../../../shared_widgets/song_selection.dart';
import '../../../core/back_dispatcher.dart';

/// A folder in the music tree: its subfolders and the songs directly inside.
class FolderNode {
  final String path; // '' = virtual top level (several storage volumes)
  final String name;
  final Map<String, FolderNode> children = {};
  final List<Song> songs = [];
  FolderNode(this.path, this.name);

  /// Songs in this folder and every folder below it.
  int get totalSongs => songs.length + children.values.fold(0, (n, c) => n + c.totalSongs);

  List<Song> get allSongs => [...songs, for (final c in children.values) ...c.allSongs];

  List<FolderNode> get sortedChildren =>
      children.values.toList()..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

String _volumeOf(String path) {
  final m = RegExp(r'^/storage/emulated/\d+').firstMatch(path) ?? RegExp(r'^/storage/[^/]+').firstMatch(path);
  if (m != null) return m[0]!;
  final i = path.indexOf('/', 1);
  return i > 0 ? path.substring(0, i) : '/';
}

String _volumeName(String volume) {
  if (volume.startsWith('/storage/emulated')) return 'Internal storage';
  if (volume.startsWith('/storage/')) return 'SD card';
  return volume.split('/').where((s) => s.isNotEmpty).lastOrNull ?? 'Storage';
}

/// Builds the folder tree. With one storage volume the tree starts there;
/// with several (phone + SD card) a virtual top level lists the volumes.
final folderTreeProvider = FutureProvider<FolderNode>((ref) async {
  final songs = await ref.watch(allSongsProvider.future);
  final volumes = <String, FolderNode>{};
  for (final s in songs) {
    final vol = _volumeOf(s.filePath);
    final root = volumes.putIfAbsent(vol, () => FolderNode(vol, _volumeName(vol)));
    final rel = s.filePath.substring(vol.length).split('/').where((p) => p.isNotEmpty).toList();
    var node = root;
    var path = vol;
    for (var i = 0; i < rel.length - 1; i++) {
      path = '$path/${rel[i]}';
      node = node.children.putIfAbsent(rel[i], () => FolderNode(path, rel[i]));
    }
    node.songs.add(s);
  }
  for (final v in volumes.values) {
    _sortSongs(v);
  }
  if (volumes.length == 1) return volumes.values.first;
  final top = FolderNode('', 'Storage');
  for (final v in volumes.values) {
    top.children[v.path] = v;
  }
  return top;
});

void _sortSongs(FolderNode n) {
  n.songs.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  for (final c in n.children.values) {
    _sortSongs(c);
  }
}

class FoldersTab extends ConsumerStatefulWidget {
  const FoldersTab({super.key});

  @override
  ConsumerState<FoldersTab> createState() => _FoldersTabState();
}

class _FoldersTabState extends ConsumerState<FoldersTab> {
  /// Path from the root to the open folder.
  final List<FolderNode> _stack = [];
  Object? _backToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _backToken = BackDispatcher.register(context, () {
        if (_stack.isEmpty) return false;
        setState(_stack.removeLast);
        return true;
      });
    });
  }

  @override
  void dispose() {
    if (_backToken != null) BackDispatcher.unregister(_backToken!);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final treeAsync = ref.watch(folderTreeProvider);
    final sel = ref.watch(songSelectionProvider('tab_folders'));
    final tapSelects = ref.watch(featureProvider(Feature.folderTapSelects));
    final library = ref.watch(allSongsProvider).valueOrNull ?? const <Song>[];
    return treeAsync.when(
      data: (root) {
        if (root.totalSongs == 0) {
          return Center(child: Text('No folders found', style: AppTextStyles.bodyMediumSecondary));
        }
        // Re-resolve the open folder against the (possibly rebuilt) tree.
        var node = root;
        final resolved = <FolderNode>[];
        for (final f in _stack) {
          final next = node.children.values.where((c) => c.path == f.path).firstOrNull;
          if (next == null) break;
          resolved.add(next);
          node = next;
        }
        final folders = node.sortedChildren;
        final songs = node.songs;

        return SongPickArea(
          selection: sel,
          pool: library,
          child: Column(
            children: [
              _Breadcrumb(
                root: root,
                stack: resolved,
                onTap: (depth) => setState(() => _stack.removeRange(depth, _stack.length)),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 160),
                  children: [
                    if (resolved.isNotEmpty)
                      ListTile(
                        leading: const SizedBox(
                          width: 48,
                          child: Icon(Icons.arrow_upward_rounded, color: AppColors.textSecondary),
                        ),
                        title: const Text('..  Up one level'),
                        onTap: () => setState(_stack.removeLast),
                      ),
                    for (final f in folders)
                      ListTile(
                        tileColor: sel.active && sel.groupPicked(f.allSongs)
                            ? AppColors.accent.withValues(alpha: 0.12)
                            : null,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                        leading: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: AppColors.accent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            f.path.startsWith('/storage') && f.path.split('/').length <= 4
                                ? Icons.sd_storage_rounded
                                : Icons.folder_rounded,
                            color: AppColors.accent,
                          ),
                        ),
                        title: Text(f.name, style: AppTextStyles.bodyLarge, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          [
                            if (f.children.isNotEmpty) '${f.children.length} folders',
                            songCountLabel(f.totalSongs),
                          ].join(' · '),
                          style: AppTextStyles.bodySmallSecondary,
                        ),
                        trailing: sel.active
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  selectionTick(sel.groupPicked(f.allSongs)),
                                  if (tapSelects)
                                    IconButton(
                                      tooltip: 'Open folder',
                                      icon: const Icon(Icons.chevron_right_rounded, color: AppColors.textSecondary),
                                      onPressed: () => setState(() => _stack.add(f)),
                                    ),
                                ],
                              )
                            : const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
                        // While selecting: tapping selects the folder (Settings → Features
                        // can switch back to "tap opens"); the arrow still opens it.
                        onTap: () => sel.active && tapSelects
                            ? sel.toggleGroup(f.allSongs)
                            : setState(() => _stack.add(f)),
                        onLongPress: () => sel.toggleGroup(f.allSongs),
                      ),
                    if (songs.isNotEmpty && folders.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Text('Songs in this folder', style: AppTextStyles.labelLarge),
                      ),
                    for (final s in songs)
                      ColoredBox(
                        color: sel.ids.contains(s.id) ? AppColors.accent.withValues(alpha: 0.12) : Colors.transparent,
                        child: SongTile(
                          song: s,
                          leading: sel.active ? selectionTick(sel.ids.contains(s.id)) : null,
                          onTap: () => sel.active
                              ? sel.toggle(s)
                              : ref.read(audioServiceProvider).playSong(s, fromList: songs),
                          onLongPress: () => sel.toggle(s),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
      loading: () => const Center(child: CircularProgressIndicator(color: AppColors.accent)),
      error: (_, __) => Center(child: Text('Could not load folders', style: AppTextStyles.bodyMediumSecondary)),
    );
  }
}

/// "Internal storage › ASIZ › 1_emotion" — tap a part to jump back to it.
class _Breadcrumb extends StatelessWidget {
  final FolderNode root;
  final List<FolderNode> stack;
  final ValueChanged<int> onTap;
  const _Breadcrumb({required this.root, required this.stack, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final parts = [root, ...stack];
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        reverse: false,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: parts.length,
        separatorBuilder: (_, __) => const Center(
          child: Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.textTertiary),
        ),
        itemBuilder: (_, i) {
          final last = i == parts.length - 1;
          return Center(
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: last ? null : () => onTap(i),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  i == 0 && root.path.isEmpty ? 'Storage' : parts[i].name,
                  style: AppTextStyles.labelLarge.copyWith(
                    color: last ? AppColors.accent : AppColors.textSecondary,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
