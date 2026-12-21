import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/lyrics_service.dart';

const _native = MethodChannel('localwave/native');

String _fmt(Duration d) {
  final m = d.inMinutes.toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  final ms = d.inMilliseconds.remainder(1000).toString().padLeft(3, '0');
  return '$m:$s.$ms';
}

/// "1:02.345" / "62.345" / "02:03" → Duration (null if invalid).
Duration? _parse(String t) {
  final m = RegExp(r'^\s*(?:(\d+):)?(\d+)(?:[.,](\d{1,3}))?\s*$').firstMatch(t);
  if (m == null) return null;
  final min = int.parse(m[1] ?? '0');
  final sec = int.parse(m[2]!);
  final ms = int.parse((m[3] ?? '0').padRight(3, '0'));
  return Duration(minutes: min, seconds: sec, milliseconds: ms);
}

/// Cut a ringtone from a song, with millisecond precision.
class RingtoneCutterScreen extends ConsumerStatefulWidget {
  final Song song;
  const RingtoneCutterScreen({super.key, required this.song});

  @override
  ConsumerState<RingtoneCutterScreen> createState() => _RingtoneCutterScreenState();
}

class _RingtoneCutterScreenState extends ConsumerState<RingtoneCutterScreen> {
  final _preview = AudioPlayer();
  StreamSubscription<Duration>? _posSub;
  List<double>? _peaks; // waveform, 0..1
  late Duration _total = widget.song.duration;
  Duration _start = Duration.zero;
  Duration _end = const Duration(seconds: 30);
  Duration _playhead = Duration.zero;
  bool _playing = false;
  bool _fadeIn = true;
  bool _fadeOut = true;
  bool _saving = false;
  late final _name = TextEditingController(text: '${widget.song.title} (ringtone)');

  @override
  void initState() {
    super.initState();
    // Pause the main player so the preview is heard clearly.
    ref.read(audioServiceProvider).pause();
    _init();
  }

  Future<void> _init() async {
    try {
      final d = await _preview.setFilePath(widget.song.filePath);
      if (d != null) _total = d;
    } catch (_) {}
    // Default: a 30 s clip starting at ~30% (often the chorus area).
    final s = Duration(milliseconds: (_total.inMilliseconds * 0.3).round());
    setState(() {
      _start = s;
      _end = _min(s + const Duration(seconds: 30), _total);
      _playhead = _start;
    });
    _posSub = _preview.positionStream.listen((p) {
      if (!mounted) return;
      if (_playing && p >= _end) {
        _preview.seek(_start); // loop the selection
      }
      setState(() => _playhead = p);
    });
    unawaited(_loadWaveform());
  }

  Duration _min(Duration a, Duration b) => a < b ? a : b;
  Duration _clamp(Duration d) => d < Duration.zero ? Duration.zero : (d > _total ? _total : d);

  /// Decodes the song to low-rate mono PCM with FFmpeg and keeps peaks.
  Future<void> _loadWaveform() async {
    try {
      final tmp = await getTemporaryDirectory();
      final out = File('${tmp.path}/waveform_${widget.song.id}.pcm');
      final session = await FFmpegKit.executeWithArguments(
          ['-y', '-i', widget.song.filePath, '-ac', '1', '-ar', '2000', '-f', 's16le', out.path]);
      if (!ReturnCode.isSuccess(await session.getReturnCode())) return;
      final bytes = await out.readAsBytes();
      out.delete().ignore();
      final samples = Int16List.view(bytes.buffer, 0, bytes.lengthInBytes ~/ 2);
      const bars = 360;
      final per = max(1, samples.length ~/ bars);
      final peaks = <double>[];
      var top = 1.0;
      for (var i = 0; i < bars && i * per < samples.length; i++) {
        var peak = 0;
        for (var j = i * per; j < min(samples.length, (i + 1) * per); j++) {
          final v = samples[j].abs();
          if (v > peak) peak = v;
        }
        peaks.add(peak.toDouble());
        top = max(top, peak.toDouble());
      }
      if (mounted) setState(() => _peaks = [for (final p in peaks) p / top]);
    } catch (_) {}
  }

  Future<void> _togglePreview() async {
    if (_playing) {
      await _preview.pause();
      setState(() => _playing = false);
    } else {
      if (_preview.position < _start || _preview.position >= _end) await _preview.seek(_start);
      setState(() => _playing = true);
      unawaited(_preview.play());
    }
  }

  void _setStart(Duration d) {
    d = _clamp(d);
    if (d >= _end - const Duration(milliseconds: 100)) d = _end - const Duration(milliseconds: 100);
    setState(() => _start = _clamp(d));
  }

  void _setEnd(Duration d) {
    d = _clamp(d);
    if (d <= _start + const Duration(milliseconds: 100)) d = _start + const Duration(milliseconds: 100);
    setState(() => _end = _clamp(d));
  }

  Future<void> _typeTime(bool isStart) async {
    final c = TextEditingController(text: _fmt(isStart ? _start : _end));
    final v = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        backgroundColor: AppColors.card,
        title: Text(isStart ? 'Start time' : 'End time'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(hintText: 'mm:ss.mmm   e.g. 01:02.345'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('OK')),
        ],
      ),
    );
    final parsed = v == null ? null : _parse(v);
    if (parsed == null) return;
    isStart ? _setStart(parsed) : _setEnd(parsed);
  }

  Future<void> _save() async {
    final lyrics = LyricsService.instance;
    if (!await lyrics.hasFileWriteAccess()) await lyrics.requestFileWriteAccess();
    setState(() => _saving = true);
    await _preview.pause();
    _playing = false;

    final safe = _name.text.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final dir = Directory('/storage/emulated/0/Ringtones');
    String outPath;
    try {
      if (!dir.existsSync()) dir.createSync(recursive: true);
      outPath = '${dir.path}/${safe.isEmpty ? 'LocalWave ringtone' : safe}.m4a';
    } catch (_) {
      final ext = await getExternalStorageDirectory();
      outPath = '${ext!.path}/${safe.isEmpty ? 'ringtone' : safe}.m4a';
    }

    final len = (_end - _start).inMilliseconds / 1000;
    final filters = <String>[
      if (_fadeIn) 'afade=t=in:st=0:d=${min(1.5, len / 4).toStringAsFixed(3)}',
      if (_fadeOut) 'afade=t=out:st=${max(0.0, len - min(2.0, len / 4)).toStringAsFixed(3)}:d=${min(2.0, len / 4).toStringAsFixed(3)}',
    ];
    // -ss/-t AFTER -i = sample-accurate cut (millisecond precision).
    final args = <String>[
      '-y', '-i', widget.song.filePath,
      '-ss', (_start.inMilliseconds / 1000).toStringAsFixed(3),
      '-t', len.toStringAsFixed(3),
      '-vn',
      if (filters.isNotEmpty) ...['-af', filters.join(',')],
      '-c:a', 'aac', '-b:a', '192k',
      outPath,
    ];
    final session = await FFmpegKit.executeWithArguments(args);
    final ok = ReturnCode.isSuccess(await session.getReturnCode());
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't create the ringtone")));
      return;
    }
    await _offerSet(outPath);
  }

  Future<void> _offerSet(String path) async {
    final type = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('Saved to Ringtones', style: AppTextStyles.headingSmall),
            ),
            ListTile(
              leading: const Icon(Icons.phone_in_talk_rounded, color: AppColors.accent),
              title: const Text('Set as phone ringtone'),
              onTap: () => Navigator.pop(ctx, 'ringtone'),
            ),
            ListTile(
              leading: const Icon(Icons.notifications_active_rounded, color: AppColors.accent),
              title: const Text('Set as notification sound'),
              onTap: () => Navigator.pop(ctx, 'notification'),
            ),
            ListTile(
              leading: const Icon(Icons.alarm_rounded, color: AppColors.accent),
              title: const Text('Set as alarm sound'),
              onTap: () => Navigator.pop(ctx, 'alarm'),
            ),
            ListTile(
              leading: const Icon(Icons.check_rounded),
              title: const Text('Just keep the file'),
              onTap: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
    if (type == null || !mounted) return;
    final res = await _native.invokeMethod<String>('setRingtone', {'path': path, 'type': type}).catchError((_) => 'error');
    if (!mounted) return;
    final msg = switch (res) {
      'ok' => 'Done! Set as your $type sound.',
      'needs_permission' => 'Allow "Modify system settings" for LocalWave, then tap Save again.',
      _ => "Couldn't set it automatically — pick it in the phone's sound settings.",
    };
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _preview.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = max(1, _total.inMilliseconds);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Text('Make a ringtone', style: AppTextStyles.headingSmall)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(widget.song.title, style: AppTextStyles.headingSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(widget.song.artist, style: AppTextStyles.bodySmallSecondary),
            const SizedBox(height: 16),
            // Waveform with draggable start/end handles.
            LayoutBuilder(builder: (context, box) {
              final w = box.maxWidth;
              double xOf(Duration d) => d.inMilliseconds / totalMs * w;
              Duration dOf(double x) => Duration(milliseconds: (x / w * totalMs).round());
              return GestureDetector(
                onHorizontalDragStart: (_) {},
                onHorizontalDragUpdate: (d) {
                  final x = d.localPosition.dx.clamp(0.0, w);
                  // Move whichever handle is closer to the finger.
                  if ((x - xOf(_start)).abs() <= (x - xOf(_end)).abs()) {
                    _setStart(dOf(x));
                  } else {
                    _setEnd(dOf(x));
                  }
                },
                onTapUp: (d) => _preview.seek(dOf(d.localPosition.dx.clamp(0.0, w))),
                child: SizedBox(
                  height: 120,
                  child: CustomPaint(
                    painter: _WavePainter(
                      peaks: _peaks,
                      start: _start.inMilliseconds / totalMs,
                      end: _end.inMilliseconds / totalMs,
                      playhead: _playhead.inMilliseconds / totalMs,
                    ),
                  ),
                ),
              );
            }),
            const SizedBox(height: 4),
            Text(
              _peaks == null ? 'Reading the waveform…' : 'Drag the green handles · tap to move the playhead',
              style: AppTextStyles.bodySmallSecondary,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            _timeRow('Start', _start, true),
            const SizedBox(height: 10),
            _timeRow('End', _end, false),
            const SizedBox(height: 10),
            Center(
              child: Text('Length: ${_fmt(_end - _start)}',
                  style: AppTextStyles.labelLarge.copyWith(color: AppColors.accent)),
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              value: _fadeIn,
              onChanged: (v) => setState(() => _fadeIn = v),
              title: const Text('Fade in'),
              contentPadding: EdgeInsets.zero,
            ),
            SwitchListTile(
              value: _fadeOut,
              onChanged: (v) => setState(() => _fadeOut = v),
              title: const Text('Fade out'),
              contentPadding: EdgeInsets.zero,
            ),
            TextField(
              controller: _name,
              decoration: InputDecoration(
                labelText: 'Ringtone name',
                filled: true,
                fillColor: AppColors.card,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _togglePreview,
                    icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                    label: Text(_playing ? 'Pause' : 'Preview'),
                    style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.content_cut_rounded),
                    label: const Text('Save'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.accent,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _timeRow(String label, Duration value, bool isStart) {
    void nudge(int ms) => isStart
        ? _setStart(value + Duration(milliseconds: ms))
        : _setEnd(value + Duration(milliseconds: ms));
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: AppColors.card, borderRadius: BorderRadius.circular(12)),
      child: Column(
        children: [
          Row(
            children: [
              Text(label, style: AppTextStyles.labelLarge),
              const Spacer(),
              InkWell(
                onTap: () => _typeTime(isStart),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(_fmt(value),
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              ),
              IconButton(
                tooltip: 'Set to playhead',
                onPressed: () => isStart ? _setStart(_playhead) : _setEnd(_playhead),
                icon: const Icon(Icons.my_location_rounded, size: 20),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            alignment: WrapAlignment.center,
            children: [
              for (final ms in const [-100, -10, 10, 100])
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  label: Text('${ms > 0 ? '+' : '−'}${ms.abs()} ms'),
                  onPressed: () => nudge(ms),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  final List<double>? peaks;
  final double start, end, playhead;
  _WavePainter({required this.peaks, required this.start, required this.end, required this.playhead});

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    final p = peaks;
    final dim = Paint()..color = Colors.white24;
    final hot = Paint()..color = AppColors.accent;
    if (p == null || p.isEmpty) {
      canvas.drawLine(Offset(0, mid), Offset(size.width, mid), dim..strokeWidth = 2);
    } else {
      final w = size.width / p.length;
      for (var i = 0; i < p.length; i++) {
        final x = i * w;
        final f = (i + 0.5) / p.length;
        final h = max(2.0, p[i] * (size.height - 8));
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(x, mid - h / 2, max(1.0, w - 0.6), h), const Radius.circular(1)),
          f >= start && f <= end ? hot : dim,
        );
      }
    }
    // Selection + handles
    final sx = start * size.width, ex = end * size.width;
    canvas.drawRect(Rect.fromLTRB(sx, 0, ex, size.height), Paint()..color = AppColors.accent.withValues(alpha: 0.10));
    final handle = Paint()
      ..color = AppColors.accent
      ..strokeWidth = 3;
    for (final x in [sx, ex]) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), handle);
      canvas.drawCircle(Offset(x, size.height - 6), 7, Paint()..color = AppColors.accent);
    }
    // Playhead
    final px = playhead * size.width;
    canvas.drawLine(Offset(px, 0), Offset(px, size.height), Paint()
      ..color = Colors.white
      ..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(covariant _WavePainter o) =>
      o.peaks != peaks || o.start != start || o.end != end || o.playhead != playhead;
}
