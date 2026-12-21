import 'part_blocks.dart';
import '../../services/app_features.dart';
import '../../services/web_lyrics_sources.dart';
import '../bp_versions/bp_versions.dart';
import 'tracklist_sheet.dart';
import '../../services/tracklist_service.dart';
import '../../shared_widgets/marquee_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/duration_formatter.dart';
import '../../data/models/lyrics_data.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/auto_sync_service.dart';
import '../../services/lyrics_settings.dart';
import '../../services/lyrics_service.dart';
import '../../services/native_bridge.dart';
import 'lyrics_editor_screen.dart';
import 'lyrics_save_helper.dart';
import 'animated_lyrics_screen.dart';
import 'lyrics_background.dart';
import 'lyrics_offset_sheet.dart';
import 'lyrics_search_sheet.dart';
import 'lyrics_sync_screen.dart';
import '../player_theme/player_theme.dart';
import 'synced_lyrics_view.dart';

/// Background color for the lyrics view, derived from the song title.
Color lyricsBackgroundFor(String seed) {
  final hue = (seed.hashCode % 360).abs().toDouble();
  return HSLColor.fromAHSL(1, hue, 0.45, 0.30).toColor();
}

/// Full-screen, Spotify-style synced lyrics.
class LyricsScreen extends ConsumerStatefulWidget {
  const LyricsScreen({super.key});

  @override
  ConsumerState<LyricsScreen> createState() => _LyricsScreenState();
}

class _LyricsScreenState extends ConsumerState<LyricsScreen> {
  String? _autoSyncAskedFor;
  @override
  void initState() {
    super.initState();
    if (LyricsSettingsNotifier.instance.current.keepScreenOn) {
      NativeBridge.setKeepScreenOn(true);
    }
  }

  @override
  void dispose() {
    NativeBridge.setKeepScreenOn(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final song = ref.watch(currentSongProvider).valueOrNull;
    final lyricsAsync = ref.watch(currentSongLyricsProvider);
    // While the next song's lyrics load, Riverpod still holds the PREVIOUS
    // song's value — never show that.
    final data = lyricsAsync.isLoading ? LyricsData.empty : (lyricsAsync.valueOrNull ?? LyricsData.empty);
    // Opening plain lyrics = OK to auto-sync (and to download the engine once).
    if (song != null && data.isNotEmpty && !data.synced && _autoSyncAskedFor != song.id) {
      _autoSyncAskedFor = song.id;
      WidgetsBinding.instance.addPostFrameCallback((_) => AutoSyncService.instance.request(song, data));
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: LyricsBackground(
        song: song,
        child: SafeArea(
        child: Column(
          children: [
            _TopBar(song: song, data: data),
            Expanded(
              child: lyricsAsync.isLoading
                  ? _buildSearching()
                  : data.isEmpty
                      ? _buildNoLyrics(song)
                      : (data.synced && ref.watch(lyricsSettingsProvider).animatedLyrics)
                          ? AnimatedLyricsStage(key: ValueKey('anim_${song?.id}'), data: data)
                          : SyncedLyricsView(
                          key: ValueKey('lyrics_${song?.id}'),
                          upcomingColor: song == null ? null : ref.watch(coverToneProvider(song)).valueOrNull?.upcoming,
                          data: data,
                          header: _UnsyncedBanner(song: song, data: data),
                          footer: _buildFooter(song, data),
                        ),
            ),
            const _BottomControls(),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildFooter(Song? song, LyricsData data) {
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              lyricsSourceLabel(data.source, data.provider),
              if (data.provider != null && data.source != LyricsSource.online) 'from ${data.provider}',
            ].join(' · '),
            style: AppTextStyles.bodySmall.copyWith(color: Colors.white70),
          ),
          if (!data.isSavedToFile && song != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: () => saveLyricsWithFeedback(context, song, data),
              icon: const Icon(Icons.save_alt_rounded, size: 18),
              label: const Text('Save into song file'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white54),
                shape: const StadiumBorder(),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSearching() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: Colors.white),
          const SizedBox(height: 16),
          Text('Looking for lyrics…', style: AppTextStyles.bodyMedium.copyWith(color: Colors.white70)),
        ],
      ),
    );
  }

  Widget _buildNoLyrics(Song? song) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.lyrics_outlined, size: 64, color: Colors.white54),
            const SizedBox(height: 16),
            Text('No lyrics found',
                style: AppTextStyles.headingMedium.copyWith(color: Colors.white)),
            const SizedBox(height: 8),
            Text(
              LyricsService.lastNetworkError != null
                  ? "Couldn't reach the internet to look for lyrics. Make sure LocalWave is allowed to use "
                      'mobile data / Wi-Fi (Settings → Apps → LocalWave → Data usage).'
                  : 'Search online, or write them yourself and sync them to the song.',
              style: AppTextStyles.bodySmall.copyWith(color: Colors.white70),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            if (song != null)
              Wrap(
                spacing: 12,
                runSpacing: 12,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => showLyricsSearchSheet(context, song),
                    icon: const Icon(Icons.search_rounded, size: 18),
                    label: const Text('Search online'),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => LyricsEditorScreen(song: song, initial: LyricsData.empty),
                    )),
                    icon: const Icon(Icons.edit_rounded, size: 18),
                    label: const Text('Write lyrics'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white54),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _UnsyncedBanner extends StatelessWidget {
  final Song? song;
  final LyricsData data;
  const _UnsyncedBanner({required this.song, required this.data});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AutoSyncStatus?>(
      stream: AutoSyncService.instance.status,
      builder: (context, snap) {
        final st = snap.data;
        final mine = st != null && st.songId == song?.id ? st : null;
        final busy = mine?.busy ?? false;
        // Synced lyrics: only show while (re-)syncing or right after a failure.
        if (data.synced && !busy && mine?.phase != AutoSyncPhase.failed) {
          return const SizedBox.shrink();
        }
        final text = mine?.message ??
            (LyricsSettingsNotifier.instance.current.autoSync
                ? "These lyrics aren't synced yet — auto-sync will start shortly"
                : "These lyrics aren't synced yet");
        return Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.2),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(busy ? Icons.graphic_eq_rounded : Icons.timer_off_outlined,
                      color: Colors.white70, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(text, style: AppTextStyles.bodySmall.copyWith(color: Colors.white)),
                  ),
                  if (song != null && !busy)
                    TextButton(
                      onPressed: () => AutoSyncService.instance.request(song!, data, force: true),
                      child: const Text('Auto-sync', style: TextStyle(color: Colors.white)),
                    ),
                  if (song != null && !busy)
                    TextButton(
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => LyricsSyncScreen(song: song!, initial: data),
                      )),
                      child: const Text('Sync by hand', style: TextStyle(color: Colors.white)),
                    ),
                ],
              ),
              if (busy) ...[
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (mine!.progress ?? 0) > 0 ? mine.progress : null,
                    minHeight: 4,
                    color: Colors.white,
                    backgroundColor: Colors.white24,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
class _TopBar extends ConsumerWidget {
  final Song? song;
  final LyricsData data;
  const _TopBar({required this.song, required this.data});

  bool get _tracklist {
    final t = TracklistService.instance.active.value;
    return t != null && t.songId == song?.id;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 30, color: Colors.white),
          ),
          Expanded(
            child: Column(
              children: [
                MarqueeText(song?.title ?? 'No song',
                    key: ValueKey('lyr_t_${song?.id}'),
                    align: TextAlign.center,
                    style: AppTextStyles.labelLarge.copyWith(color: Colors.white)),
                Text(song?.artist ?? '',
                    style: AppTextStyles.bodySmall.copyWith(color: Colors.white70),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            color: AppColors.card,
            enabled: song != null,
            onSelected: (v) => _onMenu(context, v),
            itemBuilder: (_) => [
              _item('edit', Icons.edit_rounded, data.isEmpty ? 'Write lyrics' : 'Edit lyrics'),
              if (data.isNotEmpty) _item('sync', Icons.timer_rounded, data.synced ? 'Re-sync line by line' : 'Sync timing'),
              if (data.synced) _item('offset', Icons.tune_rounded, 'Adjust timing (shift all)'),
              // Never auto-sync a tracklist: its times stay as written.
              if (data.isNotEmpty && !_tracklist)
                _item('autosync', Icons.graphic_eq_rounded, data.synced ? 'Auto-sync again' : 'Auto-sync now'),
              if (_tracklist) _item('tracklist', Icons.queue_music_rounded, 'Tracklist'),
              if (data.synced)
                CheckedPopupMenuItem<String>(
                  value: 'treat',
                  checked: _tracklist,
                  child: const Text('Treat as tracklist'),
                ),
              if (data.isNotEmpty && data.synced) _item('animated', Icons.auto_awesome_rounded, 'Animated lyrics'),
              _item('search', Icons.search_rounded, 'Search online'),
              if (data.isNotEmpty && AppFeatures.isOn(Feature.songParts))
                _item('parts', Icons.queue_music_rounded, 'Get song parts from the web'),
              if (song != null && BieberpediaSource.isBieberSong(song!) && AppFeatures.isOn(Feature.bpVersions))
                _item('bpversion', Icons.layers_rounded, 'Change version (Bieberpedia)'),
              if (data.isNotEmpty && !data.isSavedToFile)
                _item('save', Icons.save_alt_rounded, 'Save into song file'),
              if (data.isNotEmpty) _item('delete', Icons.delete_outline_rounded, 'Delete lyrics'),
            ],
          ),
        ],
      ),
    );
  }

  PopupMenuItem<String> _item(String v, IconData icon, String label) => PopupMenuItem(
        value: v,
        child: Row(children: [
          Icon(icon, size: 20, color: AppColors.textSecondary),
          const SizedBox(width: 12),
          Text(label),
        ]),
      );

  Future<void> _onMenu(BuildContext context, String v) async {
    final s = song;
    if (s == null) return;
    switch (v) {
      case 'edit':
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => LyricsEditorScreen(song: s, initial: data),
        ));
        break;
      case 'sync':
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => LyricsSyncScreen(song: s, initial: data),
        ));
        break;
      case 'autosync':
        AutoSyncService.instance.request(s, data, force: true);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Auto-sync started — listening to the song (about 1–2 minutes)…'),
        ));
        break;
      case 'tracklist':
        showTracklistSheet(context, s);
        break;
      case 'treat':
        await setTreatAsTracklist(context, s, data, !_tracklist);
        break;
      case 'animated':
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AnimatedLyricsScreen()));
        break;
      case 'offset':
        showLyricsOffsetSheet(context, s, data);
        break;
      case 'search':
        showLyricsSearchSheet(context, s);
        break;
      case 'bpversion':
        showBpVersionPicker(context, s);
        break;
      case 'parts':
        await getPartsFromWeb(context, s, data);
        break;
      case 'save':
        saveLyricsWithFeedback(context, s, data);
        break;
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: AppColors.card,
            title: const Text('Delete lyrics?'),
            content: const Text('This removes the lyrics from the song file too.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Delete', style: TextStyle(color: AppColors.error)),
              ),
            ],
          ),
        );
        if (ok == true && context.mounted) {
          await saveLyricsWithFeedback(context, s, LyricsData.empty);
        }
        break;
    }
  }
}

class _BottomControls extends ConsumerWidget {
  const _BottomControls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pos = ref.watch(playerPositionProvider).valueOrNull ?? Duration.zero;
    final dur = ref.watch(playerDurationProvider).valueOrNull ?? Duration.zero;
    final playing = ref.watch(isPlayingProvider).valueOrNull ?? false;
    final audio = ref.read(audioServiceProvider);
    final seek = ref.watch(lyricsSettingsProvider.select((s) => s.seekSeconds));
    final max = dur.inMilliseconds.toDouble();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
              overlayColor: Colors.white24,
              activeTrackColor: Colors.white,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
            ),
            child: Slider(
              value: max <= 0 ? 0 : pos.inMilliseconds.clamp(0, max).toDouble(),
              max: max <= 0 ? 1 : max,
              onChanged: max <= 0
                  ? null
                  : (v) => audio.seek(Duration(milliseconds: v.round())),
            ),
          ),
          const SizedBox(height: 6),
          // Times under the bar, then a clear gap before the buttons so
          // dragging the bar doesn't hit previous/next.
          Row(
            children: [
              Text(DurationFormatter.format(pos),
                  style: AppTextStyles.bodySmall.copyWith(color: Colors.white70)),
              const Spacer(),
              Text(DurationFormatter.format(dur),
                  style: AppTextStyles.bodySmall.copyWith(color: Colors.white70)),
            ],
          ),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _SeekButton(seconds: -seek, onTap: () => audio.seekRelative(Duration(seconds: -seek))),
              const Spacer(),
              IconButton(
                onPressed: audio.skipToPrevious,
                icon: const Icon(Icons.skip_previous_rounded, color: Colors.white, size: 32),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: audio.togglePlayPause,
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                  child: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: Colors.black, size: 34),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: audio.skipToNext,
                icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 32),
              ),
              const Spacer(),
              _SeekButton(seconds: seek, onTap: () => audio.seekRelative(Duration(seconds: seek))),
            ],
          ),
        ],
      ),
    );
  }
}

/// ⏪ / ⏩ button showing how many seconds it jumps (set in Settings).
class _SeekButton extends StatelessWidget {
  final int seconds; // negative = back
  final VoidCallback onTap;
  const _SeekButton({required this.seconds, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final back = seconds < 0;
    return InkResponse(
      onTap: onTap,
      radius: 28,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Transform(
              alignment: Alignment.center,
              transform: back ? Matrix4.identity() : (Matrix4.identity()..scale(-1.0, 1.0)),
              child: const Icon(Icons.replay_rounded, color: Colors.white, size: 40),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                '${seconds.abs()}',
                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}