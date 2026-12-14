import 'dart:io';
import 'package:flutter/material.dart';
import '../core/theme/app_colors.dart';
import '../core/theme/app_text_styles.dart';
import '../services/song_file_actions.dart' show ensureMusicFileAccess;

const _root = '/storage/emulated/0';

String _pretty(String p) => p == _root ? 'Internal storage' : p.replaceFirst('$_root/', '');

/// Full-screen folder browser: navigate the phone's storage, create folders,
/// and pick one ("Move here"). Returns the chosen folder path, or null.
Future<String?> pickFolder(BuildContext context, {String? start, String action = 'Move here', String? fileName}) async {
  if (!await ensureMusicFileAccess()) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('LocalWave needs "All files access" to browse and move files')));
    }
    return null;
  }
  if (!context.mounted) return null;
  return Navigator.of(context, rootNavigator: true).push<String>(MaterialPageRoute(
    builder: (_) => _FolderBrowser(start: start ?? _root, action: action, fileName: fileName),
  ));
}

class _FolderBrowser extends StatefulWidget {
  final String start, action;
  final String? fileName;
  const _FolderBrowser({required this.start, required this.action, this.fileName});

  @override
  State<_FolderBrowser> createState() => _FolderBrowserState();
}

class _FolderBrowserState extends State<_FolderBrowser> {
  late String _path = Directory(widget.start).existsSync() ? widget.start : _root;
  List<Directory> _dirs = [];
  int _audioCount = 0;

  static const _audioExt = {'mp3', 'm4a', 'flac', 'wav', 'ogg', 'opus', 'aac'};

  @override
  void initState() {
    super.initState();
    _list();
  }

  void _list() {
    try {
      final entries = Directory(_path).listSync(followLinks: false);
      _dirs = entries.whereType<Directory>().where((d) {
        final n = d.path.split('/').last;
        return !n.startsWith('.') && !(d.path == '$_root/Android');
      }).toList()
        ..sort((a, b) => a.path.split('/').last.toLowerCase().compareTo(b.path.split('/').last.toLowerCase()));
      _audioCount = entries
          .whereType<File>()
          .where((f) => _audioExt.contains(f.path.split('.').last.toLowerCase()))
          .length;
    } catch (_) {
      _dirs = [];
      _audioCount = 0;
    }
    setState(() {});
  }

  void _open(String p) {
    _path = p;
    _list();
  }

  bool get _atRoot => _path == _root || !_path.startsWith('$_root/');

  Future<void> _newFolder() async {
    final ctl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('New folder'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Folder name'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Create')),
        ],
      ),
    );
    final clean = (name ?? '').replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').trim();
    if (clean.isEmpty || clean == '.' || clean == '..') return;
    final dir = Directory('$_path/$clean');
    try {
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _open(dir.path);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Couldn't create the folder: $e")));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final parts = _path == _root ? <String>[] : _path.substring(_root.length + 1).split('/');
    return PopScope(
      canPop: _atRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _open(Directory(_path).parent.path);
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: const Text('Choose a folder'),
          leading: IconButton(icon: const Icon(Icons.close_rounded), onPressed: () => Navigator.pop(context)),
          actions: [
            IconButton(tooltip: 'New folder', icon: const Icon(Icons.create_new_folder_rounded), onPressed: _newFolder),
          ],
        ),
        body: Column(
          children: [
            // Shortcuts
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final (label, p) in [
                    ('Internal storage', _root),
                    ('Music', '$_root/Music'),
                    ('Download', '$_root/Download'),
                    if (widget.start != _root) ('Current folder', widget.start),
                  ])
                    if (Directory(p).existsSync())
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(label: Text(label), onPressed: () => _open(p)),
                      ),
                ],
              ),
            ),
            // Breadcrumb
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => _open(_root),
                        child: const Icon(Icons.phone_android_rounded, size: 20),
                      ),
                      for (var i = 0; i < parts.length; i++) ...[
                        const Icon(Icons.chevron_right_rounded, size: 18, color: AppColors.textTertiary),
                        TextButton(
                          onPressed: () => _open('$_root/${parts.sublist(0, i + 1).join('/')}'),
                          child: Text(parts[i],
                              style: TextStyle(
                                  color: i == parts.length - 1 ? AppColors.accent : AppColors.textSecondary,
                                  fontWeight: i == parts.length - 1 ? FontWeight.w700 : FontWeight.normal)),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                children: [
                  if (!_atRoot)
                    ListTile(
                      leading: const Icon(Icons.arrow_upward_rounded, color: AppColors.textSecondary),
                      title: const Text('..  Up one level'),
                      onTap: () => _open(Directory(_path).parent.path),
                    ),
                  for (final d in _dirs)
                    ListTile(
                      leading: const Icon(Icons.folder_rounded, color: AppColors.accent),
                      title: Text(d.path.split('/').last, maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
                      onTap: () => _open(d.path),
                    ),
                  if (_dirs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text('No folders here. Tap the + folder icon to create one.',
                          textAlign: TextAlign.center, style: AppTextStyles.bodyMediumSecondary),
                    ),
                  if (_audioCount > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                      child: Text('$_audioCount song${_audioCount == 1 ? '' : 's'} in this folder',
                          style: AppTextStyles.bodySmallSecondary),
                    ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.fileName != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text('"${widget.fileName}" → ${_pretty(_path)}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: AppTextStyles.bodySmallSecondary),
                      ),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.accent,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: () => Navigator.pop(context, _path),
                        icon: const Icon(Icons.drive_file_move_rounded),
                        label: Text(widget.action),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
