import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../services/downloads/download_manager.dart';
import '../../services/downloads/free_music_sources.dart';
import '../../shared_widgets/song_file_section.dart' show openSongFolder;
import 'release_screen.dart';

String prettyFolder(String p) => p.replaceFirst('/storage/emulated/0', 'Internal storage');

/// Search free, legal music catalogues and download songs straight into the
/// library, in the folder and format of your choice.
class DownloadsScreen extends ConsumerStatefulWidget {
  const DownloadsScreen({super.key});

  @override
  ConsumerState<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends ConsumerState<DownloadsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this);
  final _query = TextEditingController();
  MusicSource _source = MusicSource.archive;
  List<Release>? _results;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    DownloadManager.instance.source().then((s) {
      if (mounted) setState(() => _source = s);
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    _tabs.animateTo(0);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await FreeMusicCatalog.search(_source, q);
      if (mounted) setState(() => _results = r);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is SocketException || e is HttpException
            ? "Couldn't reach ${_source.label}. Check your connection and try again."
            : 'Search failed: $e');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pasteLink() async {
    final clip = (await Clipboard.getData('text/plain'))?.text ?? '';
    if (!mounted) return;
    final ctl = TextEditingController(text: clip.startsWith('http') ? clip.trim() : '');
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.card,
        title: const Text('Download from a link'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Paste a direct link to an audio file you are allowed to download '
                '(for example a free download offered by the artist).',
                style: AppTextStyles.bodySmallSecondary),
            const SizedBox(height: 12),
            TextField(
              controller: ctl,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(hintText: 'https://…/song.mp3'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Download')),
        ],
      ),
    );
    final u = Uri.tryParse(url?.trim() ?? '');
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) {
      if (url != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('That is not a valid link')));
      }
      return;
    }
    await DownloadManager.instance.addLink(u.toString());
    _tabs.animateTo(1);
  }

  @override
  Widget build(BuildContext context) {
    final dm = ref.watch(downloadManagerProvider);
    final active = dm.activeCount;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Downloads'),
        centerTitle: true,
        actions: [
          IconButton(tooltip: 'Download from a link', icon: const Icon(Icons.link_rounded), onPressed: _pasteLink),
          IconButton(
            tooltip: 'Folder & format',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => showDownloadSettings(context),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          indicatorColor: AppColors.accent,
          labelColor: AppColors.accent,
          tabs: [
            const Tab(text: 'Search'),
            Tab(text: active > 0 ? 'Downloads ($active)' : 'Downloads'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: [
          _searchTab(),
          const _DownloadList(),
        ],
      ),
    );
  }

  Widget _searchTab() {
    final results = _results;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<MusicSource>(
              segments: [
                for (final s in MusicSource.values) ButtonSegment(value: s, label: Text(s.label)),
              ],
              selected: {_source},
              showSelectedIcon: false,
              onSelectionChanged: (v) {
                setState(() => _source = v.first);
                DownloadManager.instance.setSource(v.first);
                if (_query.text.trim().isNotEmpty) _search();
              },
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(_source.description, style: AppTextStyles.bodySmallSecondary, textAlign: TextAlign.center),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: TextField(
            controller: _query,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              hintText: 'Search artists, albums, genres…',
              filled: true,
              fillColor: AppColors.surface,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: _search),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
              : _error != null
                  ? _message(Icons.wifi_off_rounded, _error!)
                  : results == null
                      ? _message(Icons.library_music_rounded,
                          'Search free and legal music: albums, EPs and live concerts that artists share for free.')
                      : results.isEmpty
                          ? _message(Icons.search_off_rounded, 'Nothing found. Try other words (artist, genre…).')
                          : ListView.builder(
                              padding: const EdgeInsets.only(bottom: 100),
                              itemCount: results.length,
                              itemBuilder: (_, i) => _ReleaseTile(release: results[i]),
                            ),
        ),
      ],
    );
  }

  Widget _message(IconData icon, String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: AppColors.textTertiary),
              const SizedBox(height: 12),
              Text(text, textAlign: TextAlign.center, style: AppTextStyles.bodyMediumSecondary),
            ],
          ),
        ),
      );
}

class _ReleaseTile extends StatelessWidget {
  final Release release;
  const _ReleaseTile({required this.release});

  @override
  Widget build(BuildContext context) {
    final r = release;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.network(
          r.coverUrl,
          width: 56,
          height: 56,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
            width: 56,
            height: 56,
            color: AppColors.surface,
            child: const Icon(Icons.album_rounded, color: AppColors.textTertiary),
          ),
        ),
      ),
      title: Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppTextStyles.bodyLarge),
      subtitle: Text(
        [r.artist, r.year, r.licenseLabel].where((s) => s.isNotEmpty).join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.bodySmallSecondary,
      ),
      trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReleaseScreen(release: r))),
    );
  }
}

class _DownloadList extends ConsumerWidget {
  const _DownloadList();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dm = ref.watch(downloadManagerProvider);
    final tasks = dm.tasks;
    if (tasks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text('Songs you download appear here.',
              textAlign: TextAlign.center, style: AppTextStyles.bodyMediumSecondary),
        ),
      );
    }
    return Column(
      children: [
        if (tasks.any((t) => !t.active))
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: dm.clearFinished,
              icon: const Icon(Icons.clear_all_rounded),
              label: const Text('Clear finished'),
            ),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 100),
            itemCount: tasks.length,
            itemBuilder: (_, i) {
              final t = tasks[i];
              final status = switch (t.state) {
                DownloadState.waiting => 'Waiting…',
                DownloadState.downloading => 'Downloading ${(t.progress * 100).round()}%',
                DownloadState.converting => 'Converting to ${t.format.label}…',
                DownloadState.done => 'Saved · ${prettyFolder(t.savedPath ?? '')}',
                DownloadState.failed => 'Failed: ${t.error}',
                DownloadState.cancelled => 'Cancelled',
              };
              return ListTile(
                leading: switch (t.state) {
                  DownloadState.done => const Icon(Icons.check_circle_rounded, color: AppColors.accent),
                  DownloadState.failed => const Icon(Icons.error_rounded, color: AppColors.error),
                  DownloadState.cancelled => const Icon(Icons.cancel_rounded, color: AppColors.textTertiary),
                  _ => SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: AppColors.accent,
                        value: t.state == DownloadState.downloading && t.progress > 0 ? t.progress : null,
                      ),
                    ),
                },
                title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  [if (t.artist.isNotEmpty) t.artist, status].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.bodySmallSecondary.copyWith(
                      color: t.state == DownloadState.failed ? AppColors.error : null),
                ),
                trailing: t.active
                    ? IconButton(
                        tooltip: 'Cancel',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => dm.cancel(t),
                      )
                    : t.state == DownloadState.done
                        ? IconButton(
                            tooltip: 'Open file location',
                            icon: const Icon(Icons.folder_open_rounded),
                            onPressed: () => openSongFolder(context, t.savedPath!),
                          )
                        : IconButton(
                            tooltip: 'Try again',
                            icon: const Icon(Icons.refresh_rounded),
                            onPressed: () => dm.retry(t),
                          ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Folder and format for downloads.
Future<void> showDownloadSettings(BuildContext context) async {
  final dm = DownloadManager.instance;
  var folder = await dm.folder();
  var format = await dm.format();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Download settings', style: AppTextStyles.headingSmall),
              const SizedBox(height: 16),
              Text('SAVE TO', style: AppTextStyles.bodySmallSecondary.copyWith(color: AppColors.accent, letterSpacing: 1)),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_rounded, color: AppColors.accent),
                title: Text(prettyFolder(folder)),
                trailing: TextButton(
                  child: const Text('Change'),
                  onPressed: () async {
                    final picked = await FilePicker.platform.getDirectoryPath();
                    if (picked == null || picked.isEmpty) return;
                    await dm.setFolder(picked);
                    setS(() => folder = picked);
                  },
                ),
              ),
              if (folder != DownloadManager.defaultFolder)
                TextButton(
                  onPressed: () async {
                    await dm.setFolder(DownloadManager.defaultFolder);
                    setS(() => folder = DownloadManager.defaultFolder);
                  },
                  child: const Text('Use the default (Music/LocalWave)'),
                ),
              const SizedBox(height: 8),
              Text('FORMAT & QUALITY',
                  style: AppTextStyles.bodySmallSecondary.copyWith(color: AppColors.accent, letterSpacing: 1)),
              RadioGroup<DownloadFormat>(
                groupValue: format,
                onChanged: (v) {
                  if (v == null) return;
                  dm.setFormat(v);
                  setS(() => format = v);
                },
                child: Column(
                  children: [
                    for (final f in DownloadFormat.values)
                      RadioListTile<DownloadFormat>(
                        contentPadding: EdgeInsets.zero,
                        value: f,
                        activeColor: AppColors.accent,
                        title: Text(f.label),
                        subtitle: Text(f.description, style: AppTextStyles.bodySmallSecondary),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Tip: converting can\'t add quality the original doesn\'t have: a 128 kbps file '
                  'saved as 320 kbps is only bigger. "Best quality" keeps the original file.',
                  style: AppTextStyles.bodySmallSecondary.copyWith(color: AppColors.textTertiary),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
