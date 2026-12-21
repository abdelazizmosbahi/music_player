import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../services/trash_service.dart';

/// Library > Trash: deleted songs kept for 30 days.
class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key});

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  final _t = TrashService.instance;
  final Set<TrashItem> _sel = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _t.load();
  }

  List<TrashItem> get _targets => _sel.isEmpty ? const [] : _sel.toList();

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: AppColors.card,
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.error, foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(c, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _restore(List<TrashItem> list) async {
    setState(() => _busy = true);
    final n = await _t.restore(list);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _sel.clear();
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Restored $n song${n == 1 ? '' : 's'}')));
  }

  Future<void> _deleteForever(List<TrashItem> list, {bool all = false}) async {
    final n = list.length;
    if (!await _confirm(all ? 'Empty the Trash?' : 'Delete forever?',
        '$n song${n == 1 ? '' : 's'} will be deleted from your phone for good. This can\'t be undone.',
        all ? 'Empty trash' : 'Delete forever')) {
      return;
    }
    await _t.deleteForever(list);
    if (mounted) setState(_sel.clear);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _t,
      builder: (context, _) {
        final items = _t.items;
        _sel.removeWhere((s) => !items.contains(s));
        return Scaffold(
          appBar: AppBar(
            title: Text(_sel.isEmpty ? 'Trash' : '${_sel.length} selected'),
            actions: [
              if (_sel.isNotEmpty)
                IconButton(
                  tooltip: 'Select all',
                  icon: const Icon(Icons.select_all_rounded),
                  onPressed: () => setState(() => _sel.addAll(items)),
                ),
              if (_sel.isEmpty && items.isNotEmpty)
                TextButton(onPressed: () => _deleteForever(List.of(items), all: true), child: const Text('Empty trash')),
            ],
          ),
          body: items.isEmpty
              ? Center(
                  child: Text('The Trash is empty.\nDeleted songs stay here for 30 days.',
                      textAlign: TextAlign.center, style: AppTextStyles.bodyMedium))
              : ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (c, i) {
                    final it = items[i];
                    final on = _sel.contains(it);
                    return ListTile(
                      leading: _sel.isEmpty
                          ? const Icon(Icons.music_note_rounded, color: AppColors.textTertiary)
                          : Checkbox(value: on, onChanged: (_) => setState(() => on ? _sel.remove(it) : _sel.add(it))),
                      title: Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${it.artist.isEmpty ? '' : '${it.artist} · '}'
                        '${it.daysLeft == 0 ? 'Deletes today' : 'Deletes in ${it.daysLeft} day${it.daysLeft == 1 ? '' : 's'}'}',
                        style: const TextStyle(color: AppColors.textTertiary),
                      ),
                      trailing: _sel.isEmpty
                          ? IconButton(
                              tooltip: 'Restore',
                              icon: const Icon(Icons.restore_rounded),
                              onPressed: _busy ? null : () => _restore([it]),
                            )
                          : null,
                      onLongPress: () => setState(() => _sel.add(it)),
                      onTap: _sel.isEmpty ? null : () => setState(() => on ? _sel.remove(it) : _sel.add(it)),
                    );
                  },
                ),
          bottomNavigationBar: _sel.isEmpty
              ? null
              : SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _busy ? null : () => _restore(_targets),
                          icon: const Icon(Icons.restore_rounded),
                          label: const Text('Restore'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busy ? null : () => _deleteForever(_targets),
                          icon: const Icon(Icons.delete_forever_rounded),
                          label: const Text('Delete forever'),
                        ),
                      ),
                    ]),
                  ),
                ),
        );
      },
    );
  }
}
