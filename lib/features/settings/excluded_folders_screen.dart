import 'package:file_picker/file_picker.dart';
import '../../core/utils/plural.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../providers/media_provider.dart';
import '../../services/excluded_folders.dart';

String _pretty(String path) => path.replaceFirst('/storage/emulated/0', 'Internal storage');

/// Settings → Library & storage → Excluded folders: an editable list.
class ExcludedFoldersScreen extends ConsumerStatefulWidget {
  const ExcludedFoldersScreen({super.key});

  @override
  ConsumerState<ExcludedFoldersScreen> createState() => _ExcludedFoldersScreenState();
}

class _ExcludedFoldersScreenState extends ConsumerState<ExcludedFoldersScreen> {
  List<String> _folders = [];

  @override
  void initState() {
    super.initState();
    ExcludedFolders.load().then((f) {
      if (mounted) setState(() => _folders = List.of(f));
    });
  }

  Future<void> _set(List<String> folders) async {
    await ExcludedFolders.save(folders);
    final saved = await ExcludedFolders.load();
    setState(() => _folders = List.of(saved));
    refreshAllData(ref); // lists update right away
  }

  Future<void> _add() async {
    // Folders that currently hold songs, plus a free folder browser.
    final songs = ref.read(allSongsProvider).valueOrNull ?? const [];
    final counts = <String, int>{};
    for (final s in songs) {
      final i = s.filePath.lastIndexOf('/');
      if (i > 0) counts.update(s.filePath.substring(0, i), (n) => n + 1, ifAbsent: () => 1);
    }
    final dirs = counts.keys.where((d) => !_folders.contains(d)).toList()..sort();
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.75,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text('Exclude a folder', style: AppTextStyles.headingSmall),
              ),
              ListTile(
                leading: const Icon(Icons.folder_open_rounded, color: AppColors.accent),
                title: const Text('Browse the phone…'),
                onTap: () async {
                  final dir = await FilePicker.platform.getDirectoryPath();
                  if (ctx.mounted) Navigator.pop(ctx, dir);
                },
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  itemCount: dirs.length,
                  itemBuilder: (_, i) => ListTile(
                    leading: const Icon(Icons.folder_rounded, color: AppColors.textSecondary),
                    title: Text(dirs[i].split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${_pretty(dirs[i])} · ${songCountLabel(counts[dirs[i]] ?? 0)}',
                        maxLines: 2, overflow: TextOverflow.ellipsis, style: AppTextStyles.bodySmallSecondary),
                    onTap: () => Navigator.pop(ctx, dirs[i]),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || picked.isEmpty) return;
    await _set([..._folders, picked]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Excluded folders'), centerTitle: true),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.accent,
        foregroundColor: Colors.black,
        onPressed: _add,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add folder'),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 100),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
            child: Text(
              'Songs in these folders (and their subfolders) are hidden from LocalWave. '
              'Nothing is deleted: remove a folder from the list to bring its songs back, '
              'with their likes, plays and playlists.',
              style: AppTextStyles.bodySmallSecondary,
            ),
          ),
          if (_folders.isEmpty)
            Padding(
              padding: const EdgeInsets.all(40),
              child: Column(
                children: [
                  const Icon(Icons.folder_off_rounded, size: 48, color: AppColors.textTertiary),
                  const SizedBox(height: 8),
                  Text('No excluded folders', style: AppTextStyles.bodyMediumSecondary),
                ],
              ),
            ),
          for (final f in _folders)
            ListTile(
              leading: const Icon(Icons.folder_off_rounded, color: AppColors.error),
              title: Text(f.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                ExcludedFolders.isBuiltIn(f) ? '${_pretty(f)} · always excluded' : _pretty(f),
                style: AppTextStyles.bodySmallSecondary,
              ),
              trailing: ExcludedFolders.isBuiltIn(f)
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: Icon(Icons.lock_rounded, color: AppColors.textTertiary, size: 20),
                    )
                  : IconButton(
                      tooltip: 'Show this folder again',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => _set(_folders.where((x) => x != f).toList()),
                    ),
            ),
        ],
      ),
    );
  }
}
