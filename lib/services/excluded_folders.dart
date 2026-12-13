import 'package:shared_preferences/shared_preferences.dart';

/// Folders whose songs are hidden from the library (Settings → Library &
/// storage → Excluded folders). Songs stay in the database, so taking a folder
/// off the list brings them back with their favorites, plays and playlists.
class ExcludedFolders {
  static const _key = 'excluded_folders';
  static List<String>? _cache;

  static Future<List<String>> load() async {
    if (_cache != null) return _cache!;
    final p = await SharedPreferences.getInstance();
    return _cache = p.getStringList(_key) ?? <String>[];
  }

  static Future<void> save(List<String> folders) async {
    final clean = {
      for (final f in folders)
        if (f.trim().isNotEmpty) f.trim().replaceAll(RegExp(r'/+$'), ''),
    }.toList()
      ..sort();
    _cache = clean;
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_key, clean);
  }

  /// SQL condition that leaves out songs inside an excluded folder, for a
  /// table/alias whose file path column is [column]. Null when nothing excluded.
  static Future<(String, List<Object>)?> sqlFilter([String column = 'filePath']) async {
    final list = await load();
    if (list.isEmpty) return null;
    final where = list.map((_) => '$column NOT LIKE ? ' r"ESCAPE '\'").join(' AND ');
    // Escape LIKE wildcards in folder names.
    final args = [for (final f in list) '${f.replaceAll('%', r'\%').replaceAll('_', r'\_')}/%'];
    return ('($where)', args.cast<Object>());
  }
}
