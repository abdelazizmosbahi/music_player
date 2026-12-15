import 'dart:async';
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
import '../../services/downloads/link_resolver.dart';
import 'song_preview.dart';
import '../../core/utils/duration_formatter.dart';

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
  SearchMode _mode = SearchMode.all;
  List<Release>? _results;
  List<SongHit>? _songs;
  bool _loading = false; // albums
  bool _songsLoading = false;
  String? _error;
  int _searchId = 0;

  @override
  void initState() {
    super.initState();
    DownloadManager.instance.source().then((s) {
      if (mounted) setState(() => _source = s);
    });
  }

  @override
  void dispose() {
    SongPreview.instance.stop();
    _tabs.dispose();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    _tabs.animateTo(0);
    final id = ++_searchId;
    final mode = _mode, source = _source;
    setState(() {
      _loading = true;
      _songsLoading = mode != SearchMode.albums;
      _error = null;
      _results = null;
      _songs = null;
    });
    String fail(Object e) => e is SocketException || e is HttpException || e is TimeoutException
        ? "Couldn't reach ${source.label}. Check your connection and try again."
        : 'Search failed: $e';
    try {
      final albums = await FreeMusicCatalog.search(source, q);
      if (!mounted || id != _searchId) return;
      setState(() {
        _results = albums;
        _loading = false;
      });
      if (mode != SearchMode.albums) {
        final songs = await FreeMusicCatalog.searchSongs(source, q, releases: albums);
        if (mounted && id == _searchId) setState(() => _songs = songs);
      }
    } catch (e) {
      if (mounted && id == _searchId) setState(() => _error = fail(e));
    } finally {
      if (mounted && id == _searchId) {
        setState(() {
          _loading = false;
          _songsLoading = false;
        });
      }
    }
  }

  void _setMode(SearchMode m) {
    if (m == _mode) return;
    final needSongs = m != SearchMode.albums && _songs == null && _results != null;
    setState(() => _mode = m);
    if (needSongs) _search();
  }

  Future<void> _pickSource() async {
    final picked = await showModalBottomSheet<MusicSource>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Search in', style: AppTextStyles.headingSmall),
            ),
            for (final src in MusicSource.values)
              ListTile(
                leading: Icon(src == _source ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    color: AppColors.accent),
                title: Text(src.label),
                subtitle: Text(src.description, style: AppTextStyles.bodySmallSecondary),
                onTap: () => Navigator.pop(ctx, src),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null || picked == _source) return;
    setState(() => _source = picked);
    DownloadManager.instance.setSource(picked);
    if (_query.text.trim().isNotEmpty) _search();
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
            Text('Paste a link to a song file, or to a web page with songs or albums on it: '
                'LocalWave finds the audio files on the page so you can pick which to download. '
                'Only download music you are allowed to.',
                style: AppTextStyles.bodySmallSecondary),
            const SizedBox(height: 12),
            TextField(
              controller: ctl,
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(hintText: 'https://…'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Download')),
        ],
      ),
    );
    if (url == null || url.trim().isEmpty || !mounted) return;
    // Reading the page can take a few seconds.
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        backgroundColor: AppColors.card,
        content: Row(
          children: [
            CircularProgressIndicator(color: AppColors.accent),
            SizedBox(width: 20),
            Expanded(child: Text('Looking for songs on this link…')),
          ],
        ),
      ),
    );
    LinkResult? result;
    String? error;
    try {
      result = await LinkResolver.resolve(url);
    } catch (e) {
      error = e.toString();
    }
    if (!mounted) return;
    nav.pop(); // the progress dialog
    if (error != null || result == null) {
      messenger.showSnackBar(SnackBar(content: Text(error ?? 'Nothing found'), duration: const Duration(seconds: 6)));
      return;
    }
    final r = result;
    if (r.archiveRelease != null) {
      nav.push(MaterialPageRoute<void>(builder: (_) => ReleaseScreen(release: r.archiveRelease!)));
    } else if (r.fmaHits.isNotEmpty || r.files.length > 1) {
      nav.push(MaterialPageRoute<void>(builder: (_) => LinkResultsScreen(result: r)));
    } else if (r.files.length == 1) {
      await DownloadManager.instance.addFiles(r.files);
      _tabs.animateTo(1);
    } else {
      messenger.showSnackBar(const SnackBar(
        content: Text('No songs found on this page. Open the album or song page itself and copy its link.'),
        duration: Duration(seconds: 6),
      ));
    }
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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: TextField(
            controller: _query,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _search(),
            decoration: InputDecoration(
              hintText: _mode == SearchMode.songs
                  ? 'Search songs…'
                  : _mode == SearchMode.albums
                      ? 'Search albums, artists, genres…'
                      : 'Search songs, albums, artists…',
              filled: true,
              fillColor: AppColors.surface,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: _search),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              ActionChip(
                avatar: const Icon(Icons.public_rounded, size: 18, color: AppColors.accent),
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [Text(_source.label), const Icon(Icons.arrow_drop_down_rounded, size: 20)],
                ),
                onPressed: _pickSource,
              ),
              const SizedBox(width: 8),
              Container(width: 1, margin: const EdgeInsets.symmetric(vertical: 10), color: AppColors.textTertiary),
              const SizedBox(width: 8),
              for (final m in SearchMode.values) ...[
                ChoiceChip(
                  label: Text(m.label),
                  selected: _mode == m,
                  showCheckmark: false,
                  selectedColor: AppColors.accent,
                  labelStyle: TextStyle(color: _mode == m ? Colors.black : null, fontWeight: FontWeight.w600),
                  onSelected: (_) => _setMode(m),
                ),
                const SizedBox(width: 6),
              ],
            ],
          ),
        ),
        Expanded(child: _resultsView()),
      ],
    );
  }

  Widget _resultsView() {
    if (_error != null) return _message(Icons.wifi_off_rounded, _error!);
    final albums = _results;
    if (albums == null && !_loading) {
      return _message(Icons.library_music_rounded,
          'Search free and legal music from ${_source.label}: songs, albums, EPs and live concerts that artists share for free.');
    }
    if (_loading) return const Center(child: CircularProgressIndicator(color: AppColors.accent));
    final songs = _songs ?? const <SongHit>[];
    final showSongs = _mode != SearchMode.albums;
    final showAlbums = _mode != SearchMode.songs;
    final songsShown = _mode == SearchMode.all ? songs.take(5).toList() : songs;

    Widget header(String t, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
          child: Row(
            children: [
              Expanded(child: Text(t, style: AppTextStyles.headingSmall)),
              if (trailing != null) trailing,
            ],
          ),
        );

    final children = <Widget>[
      if (showSongs) ...[
        if (_mode == SearchMode.all)
          header('Songs',
              trailing: songs.length > 5
                  ? TextButton(onPressed: () => _setMode(SearchMode.songs), child: Text('See all ${songs.length}'))
                  : null),
        if (_songsLoading)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(
              child: Column(
                children: [
                  CircularProgressIndicator(color: AppColors.accent),
                  SizedBox(height: 8),
                  Text('Looking inside albums for songs…'),
                ],
              ),
            ),
          )
        else if (songs.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text('No song titles match. Try the Albums filter, or other words.',
                style: AppTextStyles.bodySmallSecondary),
          )
        else
          for (final h in songsShown) _SongHitTile(hit: h),
      ],
      if (showAlbums) ...[
        if (_mode == SearchMode.all) header('Albums'),
        if (albums!.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text('No albums found.', style: AppTextStyles.bodySmallSecondary),
          )
        else
          for (final r in albums) _ReleaseTile(release: r),
      ],
    ];
    return ListView(padding: const EdgeInsets.only(bottom: 100), children: children);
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

class _SongHitTile extends StatefulWidget {
  final SongHit hit;
  const _SongHitTile({required this.hit});

  @override
  State<_SongHitTile> createState() => _SongHitTileState();
}

class _SongHitTileState extends State<_SongHitTile> {
  bool _queued = false;

  @override
  Widget build(BuildContext context) {
    final h = widget.hit;
    final t = h.track;
    final url = SongPreview.urlFor(h.release.release.id, t);
    final best = t.fileFor(DownloadFormat.original);
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 8, right: 8),
      leading: Stack(
        alignment: Alignment.center,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.network(h.release.release.coverUrl, width: 48, height: 48, fit: BoxFit.cover,
                color: Colors.black38, colorBlendMode: BlendMode.darken,
                errorBuilder: (_, __, ___) => Container(width: 48, height: 48, color: AppColors.surface)),
          ),
          PreviewButton(
            url: url,
            onPressed: () async {
              if (url != null && !await SongPreview.instance.toggle(url) && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't play the preview")));
              }
            },
          ),
        ],
      ),
      title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [
          t.artist,
          h.release.album,
          if (t.length > Duration.zero) DurationFormatter.format(t.length),
          if (best != null) best.lossless ? best.ext.toUpperCase() : (best.kbps > 0 ? '${best.kbps} kbps' : ''),
        ].where((x) => x.isNotEmpty).join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.bodySmallSecondary,
      ),
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => ReleaseScreen(release: h.release.release))),
      trailing: _queued
          ? const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.download_done_rounded, color: AppColors.accent))
          : IconButton(
              tooltip: 'Download',
              icon: const Icon(Icons.download_rounded),
              onPressed: () async {
                await DownloadManager.instance.addTracks(h.release, [t]);
                setState(() => _queued = true);
                final fmt = await DownloadManager.instance.format();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('Downloading "${t.title}" · ${fmt.label}')));
              },
            ),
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
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (tasks.any((t) => t.state == DownloadState.downloading || t.state == DownloadState.waiting))
              TextButton.icon(
                onPressed: () {
                  for (final t in tasks) {
                    if (t.state == DownloadState.downloading || t.state == DownloadState.waiting) dm.pause(t);
                  }
                },
                icon: const Icon(Icons.pause_rounded),
                label: const Text('Pause all'),
              ),
            if (tasks.any((t) => t.state == DownloadState.paused))
              TextButton.icon(
                onPressed: () {
                  for (final t in tasks.reversed) {
                    if (t.state == DownloadState.paused) dm.resume(t);
                  }
                },
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Resume all'),
              ),
            if (tasks.any((t) => !t.active))
              TextButton.icon(
                onPressed: dm.clearFinished,
                icon: const Icon(Icons.clear_all_rounded),
                label: const Text('Clear finished'),
              ),
          ],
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
                DownloadState.paused => 'Paused${t.progress > 0 ? ' at ${(t.progress * 100).round()}%' : ''}',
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
                  DownloadState.paused => SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 3,
                        color: AppColors.textTertiary,
                        value: t.progress > 0 ? t.progress : 0,
                      ),
                    ),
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
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (t.state == DownloadState.paused)
                            IconButton(
                              tooltip: 'Resume',
                              icon: const Icon(Icons.play_arrow_rounded, color: AppColors.accent),
                              onPressed: () => dm.resume(t),
                            )
                          else if (t.state == DownloadState.downloading || t.state == DownloadState.waiting)
                            IconButton(
                              tooltip: 'Pause',
                              icon: const Icon(Icons.pause_rounded),
                              onPressed: () => dm.pause(t),
                            ),
                          IconButton(
                            tooltip: 'Cancel',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => dm.cancel(t),
                          ),
                        ],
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

/// Songs found behind a pasted link: tick the ones to download.
class LinkResultsScreen extends StatefulWidget {
  final LinkResult result;
  const LinkResultsScreen({super.key, required this.result});

  @override
  State<LinkResultsScreen> createState() => _LinkResultsScreenState();
}

class _LinkResultsScreenState extends State<LinkResultsScreen> {
  late final Set<int> _picked = {for (var i = 0; i < widget.result.files.length; i++) i};

  @override
  void dispose() {
    SongPreview.instance.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final files = r.files;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(r.pageTitle.isEmpty ? 'Songs on this page' : r.pageTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (files.isNotEmpty)
            TextButton(
              onPressed: () => setState(() {
                if (_picked.length == files.length) {
                  _picked.clear();
                } else {
                  _picked.addAll([for (var i = 0; i < files.length; i++) i]);
                }
              }),
              child: Text(_picked.length == files.length ? 'None' : 'All'),
            ),
        ],
      ),
      body: r.fmaHits.isNotEmpty
          ? ListView(
              padding: const EdgeInsets.only(bottom: 100),
              children: [for (final h in r.fmaHits) _SongHitTile(hit: h)],
            )
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 120),
              itemCount: files.length + 1,
              itemBuilder: (_, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Text('${files.length} audio files found', style: AppTextStyles.bodySmallSecondary),
                  );
                }
                final f = files[i - 1];
                return CheckboxListTile(
                  value: _picked.contains(i - 1),
                  activeColor: AppColors.accent,
                  onChanged: (v) => setState(() => v == true ? _picked.add(i - 1) : _picked.remove(i - 1)),
                  secondary: PreviewButton(
                    url: f.url,
                    onPressed: () async {
                      if (!await SongPreview.instance.toggle(f.url) && context.mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(const SnackBar(content: Text("Couldn't play the preview")));
                      }
                    },
                  ),
                  title: Text(f.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text([if (f.artist.isNotEmpty) f.artist, f.ext.toUpperCase()].join(' · '),
                      style: AppTextStyles.bodySmallSecondary),
                );
              },
            ),
      bottomNavigationBar: files.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _picked.isEmpty
                      ? null
                      : () async {
                          final chosen = [for (final i in _picked.toList()..sort()) files[i]];
                          await DownloadManager.instance.addFiles(chosen);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                              content: Text('Downloading ${chosen.length} song${chosen.length == 1 ? '' : 's'}')));
                          Navigator.pop(context);
                        },
                  icon: const Icon(Icons.download_rounded),
                  label: Text('Download ${_picked.length} song${_picked.length == 1 ? '' : 's'}'),
                ),
              ),
            ),
    );
  }
}
