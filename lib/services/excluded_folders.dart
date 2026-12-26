import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';

/// Folders whose songs are hidden from the library (Settings → Library &
/// storage → Excluded folders). Songs stay in the database, so taking a folder
/// off the list brings them back with their favorites, plays and playlists.
///
/// [builtIn] folders are always excluded (call recordings…). The user's own
/// list is also kept in a small file in Documents/LocalWave, so it comes back
/// after the app is reinstalled.
class ExcludedFolders {
  static const _key = 'excluded_folders';
  static const builtIn = ['/storage/emulated/0/Music/PhoneRecord'];
  static const _backupPath = '/storage/emulated/0/Documents/LocalWave Player/excluded_folders.txt';
  static List<String>? _cache;

  static bool isBuiltIn(String f) => builtIn.any((b) => b.toLowerCase() == f.toLowerCase());

  /// Every excluded folder: built-in ones first, then the user's.
  static Future<List<String>> load() async {
    if (_cache != null) return _cache!;
    final p = await SharedPreferences.getInstance();
    var user = p.getStringList(_key);
    if (user == null) {
      // Fresh install: take the list back from the backup file.
      user = await _readBackup();
      await p.setStringList(_key, user);
    }
    return _cache = [...builtIn, ...user.where((f) => !isBuiltIn(f))];
  }

  static Future<void> save(List<String> folders) async {
    final clean = {
      for (final f in folders)
        if (f.trim().isNotEmpty && !isBuiltIn(f.trim())) f.trim().replaceAll(RegExp(r'/+$'), ''),
    }.toList()
      ..sort();
    _cache = [...builtIn, ...clean];
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_key, clean);
    await _writeBackup(clean);
  }

  static Future<List<String>> _readBackup() async {
    try {
      final f = File(_backupPath);
      if (!await f.exists()) return <String>[];
      return (await f.readAsLines()).map((l) => l.trim()).where((l) => l.startsWith('/')).toList();
    } catch (_) {
      return <String>[];
    }
  }

  static Future<void> _writeBackup(List<String> folders) async {
    try {
      final f = File(_backupPath);
      await f.parent.create(recursive: true);
      await f.writeAsString(folders.join('\n'));
    } catch (_) {} // no file access: the app's own copy still works
  }

  /// SQL condition that leaves out songs inside an excluded folder, for a
  /// table/alias whose file path column is [column]. Null when nothing excluded.
  static Future<(String, List<Object>)?> sqlFilter([String column = 'filePath']) async {
    final list = await load();
    // Case-insensitive: "PhoneRecord" and "phonerecord" are the same folder.
    // LocalWave's Trash and stems folders are always left out.
    final where = [
      '$column NOT LIKE ?',
      'LOWER($column) NOT LIKE ?',
      ...list.map((_) => 'LOWER($column) NOT LIKE ? ' r"ESCAPE '\'"),
    ].join(' AND ');
    final args = [
      '%/.LocalWaveTrash/%',
      '%/stems/%', // parts of songs, played from the song (Stems)
      for (final f in list) '${f.toLowerCase().replaceAll('%', r'\%').replaceAll('_', r'\_')}/%',
    ];
    return ('($where)', args.cast<Object>());
  }
}
