import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../services/song_file_actions.dart';
import '../../services/song_info_lookup.dart';
import '../../services/song_info_backup.dart';
import '../../providers/media_provider.dart';

/// Pops up "Fix song info?" for a song that looks like a raw download,
/// unless the user turned it off or declined it for this song.
Future<void> maybeOfferSongFix(BuildContext context, WidgetRef ref, Song song) async {
  if (!await SongInfoLookup.shouldOffer(song)) return;
  SongInfoLookup.markAsked(song.id);
  if (!context.mounted) return;
  await showFixSongInfo(context, ref, song, offer: true);
}

/// Finds the official info online and applies it, only if the user accepts.
Future<void> showFixSongInfo(BuildContext context, WidgetRef ref, Song song, {bool offer = false}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.card,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (_) => _FixSheet(song: song, offer: offer, outerRef: ref, messenger: ScaffoldMessenger.maybeOf(context)),
  );
}

class _FixSheet extends StatefulWidget {
  final Song song;
  final bool offer;
  final WidgetRef outerRef; // outlives the sheet, for saving after it closes
  final ScaffoldMessengerState? messenger;
  const _FixSheet({required this.song, required this.offer, required this.outerRef, this.messenger});

  @override
  State<_FixSheet> createState() => _FixSheetState();
}

class _FixSheetState extends State<_FixSheet> {
  late bool _asking = widget.offer; // first screen: "Fix it?"
  late final TextEditingController _query;
  List<SongMatch>? _results;
  String? _error;
  bool _loading = false;
  SongMatch? _picked;
  bool _useCover = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final (a, t) = SongInfoLookup.guess(widget.song);
    _query = TextEditingController(text: [a, t].where((s) => s.isNotEmpty).join(' '));
    if (!_asking) _search();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _asking = false;
      _loading = true;
      _error = null;
      _picked = null;
    });
    try {
      final r = await SongInfoLookup.search(widget.song, query: _query.text);
      if (!mounted) return;
      setState(() {
        _results = r;
        _picked = r.isEmpty ? null : r.first;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is SocketException || e is HttpException
            ? "Couldn't reach the internet. Check your connection and try again."
            : 'Search failed: $e');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _apply() async {
    final m0 = _picked;
    if (m0 == null) return;
    setState(() => _saving = true);
    final m = await SongInfoLookup.complete(m0);
    final art = _useCover ? await SongInfoLookup.downloadArtwork(m.artworkUrl) : null;
    final s = widget.song;
    final updated = s.copyWith(
      title: m.title.isNotEmpty ? m.title : s.title,
      artist: m.artist.isNotEmpty ? m.artist : s.artist,
      album: m.album.isNotEmpty ? m.album : s.album,
      genre: m.genre.isNotEmpty ? m.genre : s.genre,
      year: m.year > 0 ? m.year : s.year,
    );
    final where = await saveSongEdits(widget.outerRef, s, updated, newArtSource: art);
    if (art != null) {
      try {
        File(art).deleteSync();
      } catch (_) {}
    }
    if (mounted) Navigator.pop(context);
    widget.messenger?.showSnackBar(SnackBar(content: Text('Song info fixed and saved $where')));
  }

  Future<void> _restore() async {
    setState(() => _saving = true);
    final where = await restoreOriginalInfo(widget.outerRef, _libraryCopy());
    if (mounted) Navigator.pop(context);
    widget.messenger?.showSnackBar(SnackBar(content: Text('Original info restored $where')));
  }

  Song _libraryCopy() =>
      (widget.outerRef.read(allSongsProvider).valueOrNull ?? const <Song>[])
          .where((x) => x.id == widget.song.id)
          .firstOrNull ??
      widget.song;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: AnimatedSize(
          duration: const Duration(milliseconds: 200),
          child: _asking ? _askView() : _searchView(),
        ),
      ),
    );
  }

  Widget _handle() => Center(
        child: Container(
          width: 40,
          height: 4,
          margin: const EdgeInsets.only(top: 12, bottom: 12),
          decoration: BoxDecoration(color: AppColors.textTertiary, borderRadius: BorderRadius.circular(2)),
        ),
      );

  Widget _askView() {
    final s = widget.song;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _handle(),
          Row(
            children: [
              const Icon(Icons.auto_fix_high_rounded, color: AppColors.accent, size: 28),
              const SizedBox(width: 12),
              Expanded(child: Text('Fix this song\'s info?', style: AppTextStyles.headingSmall)),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'It looks like a download with no proper details:',
            style: AppTextStyles.bodySmallSecondary,
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(10)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.title, style: AppTextStyles.bodyMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 2),
                Text('${s.artist} · ${s.album}',
                    style: AppTextStyles.bodySmallSecondary, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'LocalWave can look it up online and fill in the official title, artist, album, '
            'year, genre and cover art. You see the result before anything is saved, and the '
            'current info is kept so you can restore it later.\n'
            'Asked once per song: later, use ⋮ → Fix info from internet.',
            style: AppTextStyles.bodySmallSecondary,
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Not now'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.accent, foregroundColor: Colors.black),
                  onPressed: _search,
                  icon: const Icon(Icons.travel_explore_rounded),
                  label: const Text('Find info'),
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () {
                  SongInfoLookup.setOfferEnabled(false);
                  Navigator.pop(context);
                  widget.messenger?.showSnackBar(const SnackBar(
                      content: Text('Suggestions off. Turn them back on in Settings → Features')));
                },
                child: const Text('Never suggest for any song'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _searchView() {
    final results = _results ?? const <SongMatch>[];
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(
        children: [
          _handle(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('Find official song info', style: AppTextStyles.headingSmall),
          ),
          if (SongInfoBackup.has(widget.song.id))
            TextButton.icon(
              onPressed: _saving ? null : _restore,
              icon: const Icon(Icons.restore_rounded),
              label: const Text('Restore original info'),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _query,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: 'Artist and song name',
                filled: true,
                fillColor: AppColors.surface,
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward_rounded), onPressed: _search),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: AppColors.accent))
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(_error!, textAlign: TextAlign.center, style: AppTextStyles.bodyMediumSecondary),
                        ),
                      )
                    : results.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text('No match found. Try changing the search (e.g. just artist and title).',
                                  textAlign: TextAlign.center, style: AppTextStyles.bodyMediumSecondary),
                            ),
                          )
                        : ListView.builder(
                            itemCount: results.length,
                            itemBuilder: (_, i) {
                              final m = results[i];
                              final sel = identical(m, _picked);
                              return ListTile(
                                selected: sel,
                                selectedTileColor: AppColors.accent.withValues(alpha: 0.12),
                                onTap: () => setState(() => _picked = m),
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: m.artworkUrl.isEmpty
                                      ? Container(width: 52, height: 52, color: AppColors.surface,
                                          child: const Icon(Icons.music_note_rounded))
                                      : Image.network(m.artworkUrl.replaceAll('1000x1000bb', '200x200bb'),
                                          width: 52, height: 52, fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => Container(
                                              width: 52, height: 52, color: AppColors.surface,
                                              child: const Icon(Icons.music_note_rounded))),
                                ),
                                title: Text(m.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  [m.artist, m.album, if (m.year > 0) '${m.year}', if (m.genre.isNotEmpty) m.genre]
                                      .join(' · '),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.bodySmallSecondary,
                                ),
                                trailing: sel
                                    ? const Icon(Icons.check_circle_rounded, color: AppColors.accent)
                                    : Text(m.source, style: AppTextStyles.bodySmallSecondary.copyWith(fontSize: 10)),
                              );
                            },
                          ),
          ),
          if (_picked != null) ...[
            const Divider(height: 1),
            CheckboxListTile(
              value: _useCover,
              onChanged: (v) => setState(() => _useCover = v ?? true),
              activeColor: AppColors.accent,
              dense: true,
              title: const Text('Also use the official cover art'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _saving ? null : _apply,
                  icon: _saving
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.check_rounded),
                  label: Text(_saving ? 'Saving…' : 'Apply "${_picked!.title}"', maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
