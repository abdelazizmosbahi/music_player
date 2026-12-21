import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/lyrics_service.dart';
import '../../services/web_lyrics_sources.dart';
import '../lyrics/lyrics_save_helper.dart';
import '../now_playing/song_story_overlay.dart';

/// Item 14: a Bieberpedia page with several versions of one song. You pick
/// the one that matches your file; lyrics and the cover story follow it.
Future<void> showBpVersionPicker(BuildContext context, Song song) async {
  final messenger = ScaffoldMessenger.of(context);
  final info = await BieberpediaSource.instance.rawInfoFor(song);
  if (!context.mounted) return;
  if (info == null || info.versions.isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('No Bieberpedia page with lyrics for this song')));
    return;
  }
  await BieberpediaSource.choices.load();
  if (!context.mounted) return;
  final chosen = (BieberpediaSource.choices[song.filePath] as Map?)?['v'] as String?;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (_) => _Picker(song: song, info: info, chosen: chosen),
  );
}

class _Picker extends ConsumerStatefulWidget {
  final Song song;
  final BieberpediaInfo info;
  final String? chosen;
  const _Picker({required this.song, required this.info, required this.chosen});

  @override
  ConsumerState<_Picker> createState() => _PickerState();
}

class _PickerState extends ConsumerState<_Picker> with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  List<BpVersion> get _v => widget.info.versions;

  @override
  void initState() {
    super.initState();
    final at = _v.indexWhere((v) => v.name == widget.chosen);
    _tabs = TabController(length: _v.length, vsync: this, initialIndex: at < 0 ? 0 : at);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _use(BpVersion v) async {
    final nav = Navigator.of(context);
    final song = widget.song;
    await BieberpediaSource.instance.choose(song, v.name);
    ref.invalidate(bieberpediaInfoProvider(song));
    var replace = v.lyrics != null;
    final had = await LyricsService.savedOnly(song);
    if (replace && had != null && had.synced && mounted) {
      // Never swap timed lyrics for plain ones without asking.
      replace = await showDialog<bool>(
            context: context,
            builder: (d) => AlertDialog(
              title: const Text('Keep your timed lyrics?'),
              content: Text('This song already has timed lyrics. The "${v.name}" version is saved as your '
                  'choice either way; its lyrics are plain text.'),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep timed')),
                TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Use plain')),
              ],
            ),
          ) ??
          false;
    }
    if (replace && mounted) {
      final data = OnlineLyricsResult(
        trackName: widget.info.pageTitle,
        artistName: v.artists,
        albumName: '',
        duration: Duration.zero,
        plainLyrics: v.lyrics,
        source: 'Bieberpedia',
      ).toLyrics();
      await saveLyricsWithFeedback(context, song, data);
    }
    nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final audio = ref.watch(audioServiceProvider);
    final playing = ref.watch(isPlayingProvider).valueOrNull ?? false;
    final isThis = ref.watch(currentSongProvider).valueOrNull?.id == widget.song.id;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.85,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 8, 0),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.info.pageTitle, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                Text('${_v.length} versions on Bieberpedia · pick the one that is your file',
                    style: const TextStyle(color: Colors.white60, fontSize: 13)),
              ]),
            ),
            // Compare with your file while reading.
            if (isThis)
              IconButton.filledTonal(
                iconSize: 30,
                icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                onPressed: () => playing ? audio.pause() : audio.play(),
              ),
          ]),
        ),
        TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorColor: AppColors.accent,
          labelColor: AppColors.accent,
          tabs: [
            for (final v in _v)
              Tab(text: v.name == widget.chosen ? '${v.name} ✓' : v.name),
          ],
        ),
        Expanded(
          child: TabBarView(controller: _tabs, children: [
            for (final v in _v)
              ListView(padding: const EdgeInsets.fromLTRB(20, 14, 20, 20), children: [
                if (v.artists.isNotEmpty)
                  Text(v.artists, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                if (v.date != null)
                  Text(v.date!, style: const TextStyle(color: Colors.white54, fontSize: 13)),
                const SizedBox(height: 12),
                Text(
                  v.lyrics ?? 'No lyrics on the page for this version.',
                  style: TextStyle(fontSize: 15, height: 1.45, color: v.lyrics == null ? Colors.white54 : Colors.white),
                ),
                if (v.story.isNotEmpty || widget.info.pageStory.isNotEmpty) ...[
                  const Divider(height: 32),
                  const Text('History', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  if (v.story.isNotEmpty) Text(v.story, style: const TextStyle(color: Colors.white70, height: 1.4)),
                  if (widget.info.pageStory.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(widget.info.pageStory, style: const TextStyle(color: Colors.white54, height: 1.4)),
                  ],
                ],
              ]),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: SizedBox(
              width: double.infinity,
              child: AnimatedBuilder(
                animation: _tabs,
                builder: (_, __) => FilledButton.icon(
                  icon: const Icon(Icons.check_rounded),
                  label: Text('Use this version: ${_v[_tabs.index].name}'),
                  onPressed: () => _use(_v[_tabs.index]),
                ),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
