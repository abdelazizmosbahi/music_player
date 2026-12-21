import '../../data/models/song_parts.dart';
import '../bp_versions/bp_versions.dart';
import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/duration_formatter.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import '../../services/lyrics_service.dart';
import '../../services/network_access.dart';
import '../../services/web_lyrics_sources.dart' show lastWebError;
import 'lyrics_save_helper.dart';

Future<void> showLyricsSearchSheet(BuildContext context, Song song) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _LyricsSearchSheet(song: song),
  );
}

class _LyricsSearchSheet extends StatefulWidget {
  final Song song;
  const _LyricsSearchSheet({required this.song});

  @override
  State<_LyricsSearchSheet> createState() => _LyricsSearchSheetState();
}

class _LyricsSearchSheetState extends State<_LyricsSearchSheet> {
  late final TextEditingController _title;
  late final TextEditingController _artist;
  List<OnlineLyricsResult>? _results;
  bool _loading = false;
  OnlineLyricsResult? _preview;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(
        text: LyricsService.cleanTitle(widget.song.title, widget.song.filePath));
    _artist = TextEditingController(text: LyricsService.cleanArtist(widget.song.artist));
    _search();
  }

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _loading = true;
      _preview = null;
    });
    final results = await LyricsService.instance
        .searchAll(title: _title.text.trim(), artist: _artist.text.trim());
    if (!mounted) return;
    setState(() {
      _results = results;
      _loading = false;
    });
  }

  Future<void> _use(OnlineLyricsResult r) async {
    await r.ensureLoaded();
    if (!mounted) return;
    final data = r.toLyrics();
    final navigator = Navigator.of(context);
    await saveLyricsWithFeedback(context, widget.song, data);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: Column(
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(top: 12, bottom: 12),
              decoration: BoxDecoration(
                  color: AppColors.textTertiary, borderRadius: BorderRadius.circular(2)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  if (_preview != null)
                    IconButton(
                      onPressed: () => setState(() => _preview = null),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  Text(_preview == null ? 'Search lyrics online' : 'Preview',
                      style: AppTextStyles.headingMedium),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (_preview == null) ...[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(child: _field(_title, 'Title')),
                    const SizedBox(width: 8),
                    Expanded(child: _field(_artist, 'Artist')),
                    IconButton(
                      onPressed: _loading ? null : _search,
                      icon: const Icon(Icons.search_rounded, color: AppColors.accent),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(child: _buildResults()),
            ] else
              Expanded(child: _buildPreview(_preview!)),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text('Lyrics from lrclib.net, genius.com and Bieberpedia',
                  style: AppTextStyles.bodySmallSecondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String label) => TextField(
        controller: c,
        onSubmitted: (_) => _search(),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          filled: true,
          fillColor: AppColors.surface,
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
        ),
      );

  Widget _buildResults() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: AppColors.accent));
    }
    final results = _results ?? [];
    if (results.isEmpty) {
      final err = LyricsService.lastNetworkError ?? lastWebError;
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                err != null
                    ? "LocalWave can't reach the internet.\n\n"
                        'Android may be blocking it to save battery even though mobile data is allowed. '
                        'Tap below and choose "Allow", then search again.\n\n(${_shortError(err)})'
                    : 'No lyrics found for this title and artist. Try changing them above.',
                style: AppTextStyles.bodyMediumSecondary,
                textAlign: TextAlign.center,
              ),
              if (err != null) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () async {
                    await NetworkAccess.requestUnrestricted();
                    if (mounted) _search();
                  },
                  icon: const Icon(Icons.battery_charging_full_rounded),
                  label: const Text('Allow & retry'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: Colors.black,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      itemCount: results.length,
      separatorBuilder: (_, __) => const Divider(height: 1, color: AppColors.divider),
      itemBuilder: (_, i) {
        final r = results[i];
        return ListTile(
          onTap: () {
            if (r.versions > 1) {
              // Several versions on the page: choose the one that is your file.
              final ctx = Navigator.of(context).context;
              Navigator.of(context).pop();
              showBpVersionPicker(ctx, widget.song);
              return;
            }
            setState(() => _preview = r);
          },
          title: Text(r.trackName, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${r.artistName}${r.albumName.isNotEmpty ? ' · ${r.albumName}' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                _badge(r.source.toUpperCase(), false),
                const SizedBox(width: 4),
                _badge(r.hasSynced ? 'SYNCED' : 'PLAIN', r.hasSynced),
              ]),
              const SizedBox(height: 4),
              if (r.duration > Duration.zero)
                Text(DurationFormatter.format(r.duration), style: AppTextStyles.bodySmallSecondary),
            ],
          ),
        );
      },
    );
  }

  Widget _badge(String text, bool good) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: good ? AppColors.accent.withOpacity(0.2) : AppColors.surface,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(text,
            style: AppTextStyles.labelSmall.copyWith(
                color: good ? AppColors.accent : AppColors.textSecondary)),
      );

  Widget _buildPreview(OnlineLyricsResult r) {
    return FutureBuilder<void>(
      future: r.ensureLoaded(),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator(color: AppColors.accent));
        }
        final data = r.toLyrics();
        if (data.isEmpty) {
          return Center(
            child: Text('Could not load these lyrics.', style: AppTextStyles.bodyMediumSecondary),
          );
        }
        return _buildPreviewBody(r, data);
      },
    );
  }

  Widget _buildPreviewBody(OnlineLyricsResult r, LyricsData data) {
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: data.lines.length,
            itemBuilder: (_, i) {
              final l = data.lines[i];
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (data.synced)
                      SizedBox(
                        width: 56,
                        child: Text(DurationFormatter.format(l.timestamp),
                            style: AppTextStyles.bodySmallSecondary),
                      ),
                    Expanded(child: Text(l.text.isEmpty ? '♪' : lyricDisplay(l.text))),
                  ],
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => _use(r),
              icon: const Icon(Icons.check_rounded),
              label: const Text('Use these lyrics'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.accent,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

String _shortError(String e) {
  final m = RegExp(r'(OS Error: [^,]+|Failed host lookup|Connection (refused|reset|timed out)|HandshakeException[^:]*)').firstMatch(e);
  return m?.group(0) ?? (e.length > 80 ? '${e.substring(0, 80)}…' : e);
}
