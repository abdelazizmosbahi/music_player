import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Small JSON stores for things LocalWave keeps about songs (memory
/// capsules, moments, vault, transitions, version links…).
///
/// Songs are keyed by file path, which stays the same after a reinstall
/// (song ids don't). Everything lives in `<app docs>/lw_store` and is copied
/// into the backup folder, so it comes back after a reinstall.
class SongStore {
  SongStore._(this.name, this.mirror);
  final String name;

  /// Optional copy kept in your own folder (rewritten on every change and
  /// read back after a reinstall), e.g. the collection in BIEBS.
  final String? mirror;

  static final _stores = <String, SongStore>{};
  factory SongStore(String name, {String? mirror}) => _stores.putIfAbsent(name, () => SongStore._(name, mirror));

  /// A copy kept with your Bieber files (BIEBS/[file]): survives uninstalls.
  /// Debug builds keep theirs apart.
  static String inBiebs(String file) => kDebugMode
      ? '/storage/emulated/0/Documents/LocalWave Player/debug/$file'
      : '/storage/emulated/0/Documents/LocalWave Player/$file';

  static Future<Map<String, dynamic>?> _read(File f) async {
    try {
      if (!f.existsSync()) return null;
      return Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
    } catch (_) {
      return null;
    }
  }

  /// Called after every change (BackupService hooks in here).
  static VoidCallback? onChanged;

  Map<String, dynamic> _data = {};
  bool _loaded = false;
  Future<void>? _loading;

  /// Bumps on every change, for widgets that show the data.
  final changes = ValueNotifier<int>(0);

  static Future<Directory> dir() async {
    final d = Directory('${(await getApplicationDocumentsDirectory()).path}/lw_store');
    if (!d.existsSync()) await d.create(recursive: true);
    return d;
  }

  /// Folder for files that belong to entries (capsule photos…).
  static Future<Directory> filesDir() async {
    final d = Directory('${(await dir()).path}/files');
    if (!d.existsSync()) await d.create(recursive: true);
    return d;
  }

  Future<File> _file() async => File('${(await dir()).path}/$name.json');

  /// Tests and tools: use [data] as this store, with nothing read or saved.
  @visibleForTesting
  void debugUse(Map<String, dynamic> data) {
    _data = Map<String, dynamic>.from(data);
    _loaded = true;
    _loading = Future.value();
  }

  Future<void> load() => _loading ??= () async {
        var restored = false;
        try {
          final f = await _file();
          if (f.existsSync()) _data = Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
          // Your own copy (kept on every change, so it is never behind):
          // after a reinstall, its entries come back. A missing copy is
          // written now.
          if (mirror != null) {
            final m = await _read(File(mirror!));
            if (m == null) {
              restored = true;
            } else if (m.keys.any((k) => !_data.containsKey(k))) {
              _data = {...m, ..._data};
              restored = true;
            }
          }
        } catch (e) {
          debugPrint('[SongStore:$name] $e');
        }
        _loaded = true;
        if (restored) await _save();
        changes.value++;
      }();

  bool get loaded => _loaded;

  dynamic operator [](String key) => _data[key];
  Iterable<String> get keys => _data.keys;
  Map<String, dynamic> get all => Map.unmodifiable(_data);

  Future<void> put(String key, Object? value) async {
    await load();
    if (value == null) {
      _data.remove(key);
    } else {
      _data[key] = value;
    }
    await _save();
  }

  Future<void> _save() async {
    changes.value++;
    try {
      final f = await _file();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(_data));
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('[SongStore:$name] $e');
    }
    if (mirror != null) {
      try {
        final m = File(mirror!);
        await m.parent.create(recursive: true);
        final tmp = File('${m.path}.tmp');
        await tmp.writeAsString(const JsonEncoder.withIndent('  ').convert(_data));
        await tmp.rename(m.path);
      } catch (e) {
        debugPrint('[SongStore:$name] mirror: $e');
      }
    }
    onChanged?.call();
  }

  /// A file moved or renamed inside LocalWave: entries follow it.
  static Future<void> renamePath(String from, String to) async {
    for (final s in _stores.values) {
      await s.load();
      var changed = false;
      if (s._data.containsKey(from)) {
        s._data[to] = s._data.remove(from);
        changed = true;
      }
      // Paths one level down too (e.g. the second song of a saved transition).
      for (final v in s._data.values) {
        if (v is Map && v.containsKey(from)) {
          v[to] = v.remove(from);
          changed = true;
        }
      }
      if (changed) await s._save();
    }
  }

  /// Copy every store (and its files) into [backup].
  static Future<void> backupTo(Directory backup) async {
    final src = await dir();
    await _copyTree(src, backup);
  }

  /// After a reinstall: bring back what isn't on the phone yet (entries
  /// already here win), then reload.
  static Future<void> restoreFrom(Directory backup) async {
    if (!backup.existsSync()) return;
    final dst = await dir();
    await for (final e in backup.list(recursive: true)) {
      if (e is! File) continue;
      final rel = e.path.substring(backup.path.length + 1);
      final out = File('${dst.path}/$rel');
      if (rel.endsWith('.json') && !rel.contains('/') && out.existsSync()) {
        try {
          final mine = Map<String, dynamic>.from(jsonDecode(await out.readAsString()) as Map);
          final theirs = Map<String, dynamic>.from(jsonDecode(await e.readAsString()) as Map);
          await out.writeAsString(jsonEncode({...theirs, ...mine}));
        } catch (_) {}
        continue;
      }
      if (!out.existsSync()) {
        await out.parent.create(recursive: true);
        await e.copy(out.path);
      }
    }
    for (final s in _stores.values) {
      s._loading = null;
      s._loaded = false;
      await s.load();
    }
  }

  static Future<void> _copyTree(Directory from, Directory to) async {
    await to.create(recursive: true);
    await for (final e in from.list(recursive: true)) {
      if (e is! File || e.path.endsWith('.tmp')) continue;
      final out = File('${to.path}/${e.path.substring(from.path.length + 1)}');
      await out.parent.create(recursive: true);
      if (out.existsSync() && out.lengthSync() == e.lengthSync() && e.path.contains('/files/')) continue;
      await e.copy(out.path);
    }
  }
}
