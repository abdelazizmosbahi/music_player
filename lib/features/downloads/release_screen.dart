import 'dart:io';
import '../../core/utils/plural.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/duration_formatter.dart';
import '../../services/downloads/download_manager.dart';
import '../../services/downloads/free_music_sources.dart';
import 'downloads_screen.dart' show showDownloadSettings;
import 'song_preview.dart';

/// An album / concert: preview songs and download one, several or all.
class ReleaseScreen extends ConsumerStatefulWidget {
  final Release release;
  const ReleaseScreen({super.key, required this.release});

  @override
  ConsumerState<ReleaseScreen> createState() => _ReleaseScreenState();
}

class _ReleaseScreenState extends ConsumerState<ReleaseScreen> {
  ReleaseDetail? _detail;
  String? _error;
  final Set<int> _queued = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    SongPreview.instance.stop();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await FreeMusicCatalog.load(widget.release);
      if (mounted) setState(() => _detail = d);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is SocketException || e is HttpException
            ? "Couldn't load this album. Check your connection."
            : 'Error: $e');
      }
    }
  }

  Future<void> _togglePreview(ReleaseTrack t) async {
    final url = SongPreview.urlFor(widget.release.id, t);
    if (url == null) return;
    if (!await SongPreview.instance.toggle(url) && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't play the preview")));
    }
  }

  Future<void> _download(List<int> indexes) async {
    final d = _detail!;
    final n = await DownloadManager.instance.addTracks(d, [for (final i in indexes) d.tracks[i]]);
    setState(() => _queued.addAll(indexes));
    if (!mounted) return;
    final fmt = await DownloadManager.instance.format();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(n == 1 ? 'Downloading 1 song · ${fmt.label}' : 'Downloading $n songs · ${fmt.label}'),
      persist: false,
      duration: const Duration(seconds: 4),
      action: SnackBarAction(label: 'Settings', onPressed: () => showDownloadSettings(context)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    final r = widget.release;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'Folder & format',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => showDownloadSettings(context),
          ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_error!, style: AppTextStyles.bodyMediumSecondary),
                  TextButton(onPressed: _load, child: const Text('Try again')),
                ],
              ),
            )
          : d == null
              ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
              : ListView(
                  padding: const EdgeInsets.only(bottom: 100),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.network(
                              d.coverUrl,
                              width: 120,
                              height: 120,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 120,
                                height: 120,
                                color: AppColors.surface,
                                child: const Icon(Icons.album_rounded, size: 48, color: AppColors.textTertiary),
                              ),
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(d.album, style: AppTextStyles.headingSmall, maxLines: 3, overflow: TextOverflow.ellipsis),
                                const SizedBox(height: 4),
                                Text(r.artist, style: AppTextStyles.bodyMediumSecondary),
                                const SizedBox(height: 4),
                                Text(
                                  [r.year, if (d.genre.isNotEmpty) d.genre, songCountLabel(d.tracks.length)]
                                      .where((s) => s.isNotEmpty)
                                      .join(' · '),
                                  style: AppTextStyles.bodySmallSecondary,
                                ),
                                if (r.licenseLabel.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: AppColors.accent.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(r.licenseLabel,
                                        style: AppTextStyles.bodySmallSecondary.copyWith(color: AppColors.accent)),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (d.tracks.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text('No downloadable songs in this release.',
                            textAlign: TextAlign.center, style: AppTextStyles.bodyMediumSecondary),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.accent,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          onPressed: () => _download([for (var i = 0; i < d.tracks.length; i++) i]),
                          icon: const Icon(Icons.download_rounded),
                          label: Text(d.tracks.length == 1 ? 'Download' : 'Download all ${songCountLabel(d.tracks.length)}'),
                        ),
                      ),
                    const SizedBox(height: 8),
                    for (var i = 0; i < d.tracks.length; i++) _trackTile(i, d.tracks[i]),
                  ],
                ),
    );
  }

  Widget _trackTile(int i, ReleaseTrack t) {
    final best = t.fileFor(DownloadFormat.original);
    final info = [
      if (t.length > Duration.zero) DurationFormatter.format(t.length),
      if (best != null) best.lossless ? best.ext.toUpperCase() : '${best.ext.toUpperCase()} ${best.kbps > 0 ? '${best.kbps} kbps' : ''}'.trim(),
    ].join(' · ');
    return ListTile(
      leading: PreviewButton(url: SongPreview.urlFor(widget.release.id, t), onPressed: () => _togglePreview(t)),
      title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        [if (t.artist != widget.release.artist && t.artist.isNotEmpty) t.artist, info].where((s) => s.isNotEmpty).join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.bodySmallSecondary,
      ),
      trailing: _queued.contains(i)
          ? const Padding(
              padding: EdgeInsets.all(12),
              child: Icon(Icons.download_done_rounded, color: AppColors.accent),
            )
          : IconButton(
              tooltip: 'Download',
              icon: const Icon(Icons.download_rounded),
              onPressed: () => _download([i]),
            ),
    );
  }
}

/// Play/stop button that follows the shared preview player.
class PreviewButton extends StatelessWidget {
  final String? url;
  final VoidCallback onPressed;
  const PreviewButton({super.key, required this.url, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: SongPreview.instance.playing,
      builder: (_, now, __) {
        final on = url != null && now == url;
        return IconButton(
          tooltip: on ? 'Stop preview' : 'Preview',
          icon: Icon(on ? Icons.stop_circle_rounded : Icons.play_circle_rounded, color: AppColors.accent, size: 34),
          onPressed: url == null ? null : onPressed,
        );
      },
    );
  }
}
