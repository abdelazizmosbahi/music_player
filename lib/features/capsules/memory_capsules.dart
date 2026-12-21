import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/app_features.dart';
import '../../services/lock_screen_player_controller.dart';
import '../../services/song_store.dart';

/// A note (and maybe a photo) pinned to a song. It comes back when you play
/// the song a year later — and again every year after that.
class Capsule {
  final String id;
  final String text;
  final String? photo; // file in SongStore.filesDir
  final DateTime createdAt;
  final DateTime? shownAt;
  const Capsule({required this.id, required this.text, this.photo, required this.createdAt, this.shownAt});

  factory Capsule.fromJson(Map<String, dynamic> j) => Capsule(
        id: j['id'] as String,
        text: j['text'] as String? ?? '',
        photo: j['photo'] as String?,
        createdAt: DateTime.parse(j['createdAt'] as String),
        shownAt: j['shownAt'] == null ? null : DateTime.parse(j['shownAt'] as String),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        if (photo != null) 'photo': photo,
        'createdAt': createdAt.toIso8601String(),
        if (shownAt != null) 'shownAt': shownAt!.toIso8601String(),
      };

  /// Ready to come back: at least a year old, and not shown in the last year.
  bool due(DateTime now) =>
      now.difference(createdAt).inDays >= 365 && (shownAt == null || now.difference(shownAt!).inDays >= 365);
}

class Capsules {
  static final store = SongStore('capsules');

  static Future<List<Capsule>> of(String filePath) async {
    await store.load();
    final list = (store[filePath] as List?) ?? const [];
    return [for (final j in list) Capsule.fromJson(Map<String, dynamic>.from(j as Map))]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  static Future<void> _write(String filePath, List<Capsule> list) =>
      store.put(filePath, list.isEmpty ? null : [for (final c in list) c.toJson()]);

  static Future<void> add(String filePath, String text, String? pickedPhoto) async {
    String? photo;
    if (pickedPhoto != null) {
      final dir = await SongStore.filesDir();
      final ext = pickedPhoto.contains('.') ? pickedPhoto.split('.').last : 'jpg';
      photo = 'capsule_${DateTime.now().millisecondsSinceEpoch}.$ext';
      await File(pickedPhoto).copy('${dir.path}/$photo');
    }
    final list = await of(filePath);
    list.add(
        Capsule(id: '${DateTime.now().microsecondsSinceEpoch}', text: text, photo: photo, createdAt: DateTime.now()));
    await _write(filePath, list);
  }

  static Future<void> remove(String filePath, Capsule c) async {
    final list = await of(filePath)
      ..removeWhere((x) => x.id == c.id);
    if (c.photo != null) {
      final f = File('${(await SongStore.filesDir()).path}/${c.photo}');
      if (f.existsSync()) await f.delete();
    }
    await _write(filePath, list);
  }

  static Future<File?> photoFile(Capsule c) async {
    if (c.photo == null) return null;
    final f = File('${(await SongStore.filesDir()).path}/${c.photo}');
    return f.existsSync() ? f : null;
  }

  static StreamSubscription<Song?>? _sub;
  static StreamSubscription<bool>? _playSub;
  static Song? _song;
  static String? _checked;

  /// Watches the playing song and opens its capsules when they are due
  /// (once it really plays, not when the last song is restored at launch).
  static void start() {
    final audio = appContainer?.read(audioServiceProvider);
    if (audio == null) return;
    _song = audio.currentSong; // the restored song was announced before we listened
    _sub ??= audio.currentSongStream.listen((s) {
      _song = s;
      if (audio.isPlaying) _check();
    });
    _playSub ??= audio.playingStream.listen((playing) {
      _song ??= audio.currentSong;
      if (playing) _check();
    });
  }

  static Future<void> _check() async {
    final s = _song;
    if (s == null || _checked == s.filePath || !AppFeatures.isOn(Feature.memoryCapsules)) return;
    _checked = s.filePath;
    final now = DateTime.now();
    final list = await of(s.filePath);
    final due = list.where((c) => c.due(now)).toList();
    if (due.isEmpty) return;
    await _write(s.filePath, [
      for (final c in list)
        due.any((d) => d.id == c.id)
            ? Capsule(id: c.id, text: c.text, photo: c.photo, createdAt: c.createdAt, shownAt: now)
            : c,
    ]);
    final ctx = LockScreenPlayerController.navigatorKey.currentState?.overlay?.context;
    if (ctx != null && ctx.mounted) unawaited(_showDue(ctx, s, due));
  }

  static Future<void> _showDue(BuildContext context, Song s, List<Capsule> due) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          icon: const Icon(Icons.hourglass_bottom_rounded, color: AppColors.accent, size: 36),
          title: Text(due.length == 1 ? 'A memory from ${_ago(due.first.createdAt)}' : '${due.length} memories',
              textAlign: TextAlign.center),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(shrinkWrap: true, children: [
              Text(s.title, style: AppTextStyles.bodySmallSecondary, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              for (final c in due) _CapsuleCard(c),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
        ),
      );
}

String _ago(DateTime t) {
  final days = DateTime.now().difference(t).inDays;
  if (days >= 365) {
    final y = days ~/ 365;
    return y == 1 ? 'a year ago' : '$y years ago';
  }
  if (days >= 30) return '${days ~/ 30} months ago';
  if (days >= 1) return days == 1 ? 'yesterday' : '$days days ago';
  return 'today';
}

String _date(DateTime t) => '${t.day} ${const [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ][t.month - 1]} ${t.year}';

class _CapsuleCard extends StatelessWidget {
  final Capsule c;
  final VoidCallback? onDelete;
  const _CapsuleCard(this.c, {this.onDelete});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.surfaceElevated, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        FutureBuilder<File?>(
          future: Capsules.photoFile(c),
          builder: (_, snap) => snap.data == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(snap.data!, height: 160, width: double.infinity, fit: BoxFit.cover),
                  ),
                ),
        ),
        if (c.text.isNotEmpty) Text(c.text, style: AppTextStyles.bodyMedium),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: Text(
              '${_date(c.createdAt)}${c.shownAt != null ? ' · came back ${_date(c.shownAt!)}' : ''}',
              style: AppTextStyles.bodySmallSecondary,
            ),
          ),
          if (onDelete != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.delete_outline_rounded, size: 20),
              onPressed: onDelete,
            ),
        ]),
      ]),
    );
  }
}

/// Song menu → Memory capsule: your capsules for this song, and a new one.
Future<void> showCapsulesSheet(BuildContext context, Song song) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (_) => _CapsulesSheet(song),
    );

class _CapsulesSheet extends StatefulWidget {
  final Song song;
  const _CapsulesSheet(this.song);
  @override
  State<_CapsulesSheet> createState() => _CapsulesSheetState();
}

class _CapsulesSheetState extends State<_CapsulesSheet> {
  final _text = TextEditingController();
  String? _photo;
  bool _saving = false;
  late Future<List<Capsule>> _list = Capsules.of(widget.song.filePath);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image, compressionQuality: 0);
    final p = r?.files.single.path;
    if (p != null) setState(() => _photo = p);
  }

  Future<void> _save() async {
    if (_text.text.trim().isEmpty && _photo == null) return;
    setState(() => _saving = true);
    await Capsules.add(widget.song.filePath, _text.text.trim(), _photo);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _photo = null;
      _text.clear();
      _list = Capsules.of(widget.song.filePath);
    });
    FocusScope.of(context).unfocus();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Saved. It comes back when you play this song a year from now.')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (_, scroll) => ListView(controller: scroll, padding: const EdgeInsets.all(20), children: [
          Row(children: [
            const Icon(Icons.hourglass_bottom_rounded, color: AppColors.accent),
            const SizedBox(width: 10),
            Expanded(child: Text('Memory capsule', style: AppTextStyles.headingSmall)),
          ]),
          const SizedBox(height: 4),
          Text(
              'Write a note or add a photo for "${widget.song.title}". '
              'It stays on your phone and comes back when you play this song a year from now.',
              style: AppTextStyles.bodySmallSecondary),
          const SizedBox(height: 14),
          TextField(
            controller: _text,
            minLines: 2,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Where are you, who are you with, how does it feel…'),
          ),
          const SizedBox(height: 10),
          if (_photo != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Stack(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(File(_photo!), height: 140, width: double.infinity, fit: BoxFit.cover),
                ),
                Positioned(
                  right: 4,
                  top: 4,
                  child: IconButton.filledTonal(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => setState(() => _photo = null),
                  ),
                ),
              ]),
            ),
          Row(children: [
            OutlinedButton.icon(
              onPressed: _pick,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: Text(_photo == null ? 'Add photo' : 'Change photo'),
            ),
            const Spacer(),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.lock_clock_rounded),
              label: const Text('Seal it'),
            ),
          ]),
          const SizedBox(height: 20),
          FutureBuilder<List<Capsule>>(
            future: _list,
            builder: (_, snap) {
              final list = snap.data ?? const [];
              if (list.isEmpty) return const SizedBox.shrink();
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Your capsules for this song', style: AppTextStyles.bodyMediumSecondary),
                const SizedBox(height: 8),
                for (final c in list)
                  _CapsuleCard(c, onDelete: () async {
                    await Capsules.remove(widget.song.filePath, c);
                    if (mounted) setState(() => _list = Capsules.of(widget.song.filePath));
                  }),
              ]);
            },
          ),
        ]),
      ),
    );
  }
}
