import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../data/models/song.dart';
import '../../providers/media_provider.dart';
import '../../services/song_store.dart';
import '../../shared_widgets/song_tile.dart';

/// Vault: a separate shelf for unreleased songs, with a version label, a
/// source note and the date added. Optionally kept out of the main library
/// and shuffle, and locked with a PIN. Lives in a SongStore, so it's in the
/// backup and follows renamed / moved files.
class Vault {
  static final store = SongStore('vault');
  static const _settings = '#settings';

  static Map<String, dynamic> get _cfg => Map<String, dynamic>.from((store[_settings] as Map?) ?? const {});
  static bool get hidden => _cfg['hide'] == true;
  static String? get _pin => _cfg['pin'] as String?;
  static bool get locked => _pin != null;
  static bool _unlocked = false;

  static Future<void> _setCfg(String k, Object? v) async {
    await store.load();
    final c = _cfg;
    v == null ? c.remove(k) : c[k] = v;
    await store.put(_settings, c);
  }

  static Future<void> setHidden(bool v) => _setCfg('hide', v);
  /// FNV-1a: the same on every run and app version (String.hashCode isn't promised to be).
  static String _hash(String pin) {
    var h = 0x811c9dc5;
    for (final c in 'lw-vault-$pin'.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    return 'f${h.toRadixString(16)}';
  }
  static Future<void> setPin(String? pin) => _setCfg('pin', pin == null ? null : _hash(pin));
  static bool checkPin(String pin) => _pin == _hash(pin);

  static bool contains(Song s) => store[s.filePath] is Map;
  static Map<String, dynamic>? info(Song s) {
    final m = store[s.filePath];
    return m is Map ? Map<String, dynamic>.from(m) : null;
  }

  static Future<void> put(Song s, {required String label, required String note}) async {
    await store.load();
    final old = info(s);
    await store.put(s.filePath, {
      'label': label,
      'note': note,
      'added': old?['added'] ?? DateTime.now().toIso8601String(),
    });
  }

  static Future<void> remove(Song s) => store.put(s.filePath, null);

  /// Main-library filter (used by allSongsProvider).
  static Future<List<Song>> filter(List<Song> songs) async {
    await store.load();
    if (!hidden) return songs;
    return songs.where((s) => !contains(s)).toList();
  }
}

/// Everything in the Vault, straight from the database (not filtered).
final vaultSongsProvider = FutureProvider<List<Song>>((ref) async {
  void bump() => ref.invalidateSelf();
  Vault.store.changes.addListener(bump);
  ref.onDispose(() => Vault.store.changes.removeListener(bump));
  await Vault.store.load();
  final all = await ref.watch(mediaRepositoryProvider).getAllSongs();
  final list = all.where(Vault.contains).toList()
    ..sort((a, b) => (Vault.info(b)?['added'] as String? ?? '').compareTo(Vault.info(a)?['added'] as String? ?? ''));
  return list;
});

/// Opens the Vault, asking for the PIN first when it's locked.
Future<void> openVault(BuildContext context) async {
  await Vault.store.load();
  if (!context.mounted) return;
  if (Vault.locked && !Vault._unlocked) {
    final pin = await _askPin(context, 'Vault PIN');
    if (pin == null || !context.mounted) return;
    if (!Vault.checkPin(pin)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Wrong PIN')));
      return;
    }
    Vault._unlocked = true; // until the app is closed
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VaultScreen()));
}

Future<String?> _askPin(BuildContext context, String title) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        obscureText: true,
        keyboardType: TextInputType.number,
        maxLength: 8,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: const InputDecoration(hintText: '4 to 8 digits'),
        onSubmitted: (v) => Navigator.pop(ctx, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => c.text.length >= 4 ? Navigator.pop(ctx, c.text) : null,
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// Song menu → Vault: add / edit label and source note / take it out.
Future<void> showVaultSheet(BuildContext context, Song song) async {
  await Vault.store.load();
  if (!context.mounted) return;
  final info = Vault.info(song);
  final label = TextEditingController(text: info?['label'] as String? ?? song.version);
  final note = TextEditingController(text: info?['note'] as String? ?? '');
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surface,
    builder: (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.of(ctx).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.lock_rounded, color: AppColors.accent),
          const SizedBox(width: 12),
          Expanded(
            child: Text(info == null ? 'Add to Vault' : 'In your Vault',
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          ),
        ]),
        const SizedBox(height: 6),
        Text('A shelf for unreleased songs: "${song.title}"', style: const TextStyle(color: Colors.white60)),
        const SizedBox(height: 12),
        TextField(controller: label, decoration: const InputDecoration(labelText: 'Version (Demo, Leak, V2, Snippet…)')),
        TextField(controller: note, decoration: const InputDecoration(labelText: 'Source note (where it came from)')),
        const SizedBox(height: 16),
        Row(children: [
          if (info != null)
            TextButton.icon(
              onPressed: () async {
                await Vault.remove(song);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              icon: const Icon(Icons.lock_open_rounded),
              label: const Text('Take out'),
            ),
          const Spacer(),
          FilledButton.icon(
            onPressed: () async {
              await Vault.put(song, label: label.text.trim(), note: note.text.trim());
              if (ctx.mounted) Navigator.pop(ctx);
            },
            icon: const Icon(Icons.lock_rounded),
            label: Text(info == null ? 'Put in Vault' : 'Save'),
          ),
        ]),
      ]),
    ),
  );
}

class VaultScreen extends ConsumerWidget {
  const VaultScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(vaultSongsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Vault')),
      body: ValueListenableBuilder<int>(
        valueListenable: Vault.store.changes,
        builder: (_, __, ___) => ListView(children: [
          SwitchListTile(
            secondary: const Icon(Icons.visibility_off_rounded),
            title: const Text('Keep out of the library and shuffle'),
            subtitle: const Text('Vault songs then only show here'),
            value: Vault.hidden,
            onChanged: (v) async {
              await Vault.setHidden(v);
              ref.invalidate(allSongsProvider);
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.pin_rounded),
            title: const Text('Lock with a PIN'),
            subtitle: const Text('Asked once each time the app starts'),
            value: Vault.locked,
            onChanged: (v) async {
              if (!v) return Vault.setPin(null);
              final pin = await _askPin(context, 'Choose a PIN');
              if (pin != null) await Vault.setPin(pin);
            },
          ),
          const Divider(),
          ...songs.when(
            loading: () => [const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))],
            error: (e, _) => [Text('$e')],
            data: (list) => list.isEmpty
                ? [
                    const Padding(
                      padding: EdgeInsets.all(32),
                      child: Text('Nothing here yet. In the player, ⋮ > Vault puts a song on this shelf.',
                          textAlign: TextAlign.center, style: TextStyle(color: Colors.white54)),
                    )
                  ]
                : [
                    for (final s in list)
                      _VaultRow(song: s, onTap: () => ref.read(audioServiceProvider).playSong(s, fromList: list)),
                  ],
          ),
        ]),
      ),
    );
  }
}

class _VaultRow extends StatelessWidget {
  final Song song;
  final VoidCallback onTap;
  const _VaultRow({required this.song, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final i = Vault.info(song) ?? const {};
    final label = (i['label'] as String? ?? '').trim();
    final note = (i['note'] as String? ?? '').trim();
    final added = DateTime.tryParse(i['added'] as String? ?? '');
    final date = added == null ? '' : '${added.day}/${added.month}/${added.year}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SongTile(
        song: song,
        onTap: onTap,
        onMoreTap: () => showVaultSheet(context, song),
      ),
      Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.fromLTRB(108, 0, 16, 10),
        child: Text(
          [if (label.isNotEmpty) label, if (note.isNotEmpty) note, if (date.isNotEmpty) 'added $date'].join(' · '),
          style: const TextStyle(color: Colors.white54, fontSize: 13),
        ),
      ),
    ]);
  }
}
