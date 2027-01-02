import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'firebase_service.dart';
import 'note_editor.dart';

class HomeScreen extends StatefulWidget {
  final User user;
  final bool isDark;
  final ValueChanged<bool> onSetDark;
  const HomeScreen({super.key, required this.user, required this.isDark, required this.onSetDark});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _fb = FirebaseService.instance;
  final _search = TextEditingController();
  StreamSubscription? _nbSub, _noteSub;
  int _tab = 0;
  String _filter = 'all';
  bool _loading = true;
  String? _err;
  List<Map<String, dynamic>> _nbs = [], _notes = [];

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      await _fb.ensureWorkspace(widget.user);
      final d = await _fb.getDarkMode(widget.user.uid);
      if (d != null && d != widget.isDark && mounted) widget.onSetDark(d);
      if (!mounted) return;
      _nbSub = _fb.watchNotebooks(widget.user.uid).listen(
        (l) => mounted ? setState(() { _nbs = l; _loading = false; _err = null; }) : null,
        onError: (e) => mounted ? setState(() { _loading = false; _err = '$e'; }) : null,
      );
      _noteSub = _fb.watchNotes(widget.user.uid).listen(
        (l) => mounted ? setState(() { _notes = l; _loading = false; _err = null; }) : null,
        onError: (e) => mounted ? setState(() { _loading = false; _err = '$e'; }) : null,
      );
    } catch (e) {
      if (mounted) setState(() { _loading = false; _err = '$e'; });
    }
  }

  @override
  void dispose() {
    _nbSub?.cancel();
    _noteSub?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _toast(Object e) => mounted ? ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Lỗi: $e'))) : null;

  Future<bool> _confirm(String title, String ok) async =>
      (await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Hủy')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
          ],
        ),
      )) ??
      false;

  Future<void> _editNotebook({Map<String, dynamic>? nb}) async {
    final c = TextEditingController(text: nb?['name'] as String? ?? '');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(nb == null ? 'Tạo sổ tay' : 'Đổi tên sổ tay'),
        content: TextField(controller: c, autofocus: true, decoration: const InputDecoration(hintText: 'Tên sổ tay')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Hủy')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Lưu')),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await _fb.saveNotebook(widget.user.uid, name, id: nb?['id'] as String?);
    } catch (e) {
      _toast(e);
    }
  }

  void _openEditor({Map<String, dynamic>? note}) {
    if (_nbs.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NoteEditorScreen(
          uid: widget.user.uid,
          notebooks: _nbs,
          note: note,
          defaultNbId: (_filter != 'all' && _filter != 'pinned') ? _filter : null,
          onSave: (n, checks, isNew, {addPhotos = const {}, delPhotos = const []}) async {
            try {
              await _fb.saveNote(widget.user.uid, n, checks, isNew: isNew, addPhotos: addPhotos, delPhotos: delPhotos);
              await Notify.instance.schedule(n['id'], n['title'], n['body'], n['reminderAt'] ?? '');
            } catch (e) {
              _toast(e);
            }
          },
          onDelete: (id) async {
            try {
              await _fb.deleteNote(widget.user.uid, id);
              await Notify.instance.cancel(id);
            } catch (e) {
              _toast(e);
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_err != null && _nbs.isEmpty) {
      return Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(_err!, textAlign: TextAlign.center),
            FilledButton(onPressed: () { setState(() { _loading = true; _err = null; }); _init(); }, child: const Text('Thử lại')),
          ]),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(['Sổ tay ghi chú', 'Sổ tay', 'Cài đặt'][_tab]),
        actions: [IconButton(onPressed: () => widget.onSetDark(!widget.isDark), icon: Icon(widget.isDark ? Icons.light_mode : Icons.dark_mode))],
      ),
      body: [_notesTab(), _nbsTab(), _settingsTab()][_tab],
      floatingActionButton: _tab == 2 ? null : FloatingActionButton(onPressed: _tab == 0 ? _openEditor : _editNotebook, child: const Icon(Icons.add)),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.description_outlined), label: 'Ghi chú'),
          NavigationDestination(icon: Icon(Icons.folder_outlined), label: 'Sổ tay'),
          NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Cài đặt'),
        ],
      ),
    );
  }

  Widget _notesTab() {
    final s = Theme.of(context).colorScheme;
    final nbMap = {for (final nb in _nbs) nb['id'] as String: nb['name'] as String};
    final active = (_filter == 'all' || _filter == 'pinned' || nbMap.containsKey(_filter)) ? _filter : 'all';
    final q = _search.text.trim().toLowerCase();
    final filtered = _notes.where((n) {
      if (active == 'pinned' && n['isPinned'] != true) return false;
      if (active != 'all' && active != 'pinned' && n['notebookId'] != active) return false;
      return q.isEmpty || '${n['title']} ${n['body']} ${nbMap[n['notebookId']] ?? ''}'.toLowerCase().contains(q);
    }).toList();

    Widget card(Map<String, dynamic> n) {
      final key = n['color'] as String? ?? 'default';
      final pastel = key != 'default';
      final fg = pastel ? const Color(0xFF1D1B20) : s.onSurface;
      final photos = (n['photoPaths'] as List?)?.length ?? 0;
      final total = (n['checklistTotalCount'] as num?)?.toInt() ?? 0;
      final done = (n['checklistDoneCount'] as num?)?.toInt() ?? 0;
      final rem = DateTime.tryParse('${n['reminderAt'] ?? ''}');
      final meta = [
        if (total > 0) '☑ $done/$total',
        if (rem != null) '⏰ ${DateFormat('HH:mm dd/MM').format(rem)}',
        if (photos > 0) '📷 $photos',
        nbMap[n['notebookId']] ?? 'Ghi chú chung',
      ].join(' · ');
      return Card.outlined(
        color: pastel ? Color(noteColors[key]!) : s.surfaceContainerLow,
        child: ListTile(
          onTap: () => _openEditor(note: n),
          title: Text('${n['title']}'.trim().isEmpty ? 'Không tiêu đề' : '${n['title']}', style: TextStyle(color: fg, fontWeight: FontWeight.w500)),
          subtitle: Text(['${n['body']}'.trim(), meta].where((e) => e.isNotEmpty).join('\n'), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg.withValues(alpha: 0.78))),
          trailing: n['isPinned'] == true ? Icon(Icons.push_pin, size: 18, color: fg) : Text(DateFormat('dd/MM').format(toDate(n['updatedAt'])), style: TextStyle(color: fg, fontSize: 12)),
        ),
      );
    }

    final pinned = filtered.where((n) => n['isPinned'] == true);
    final other = filtered.where((n) => n['isPinned'] != true);
    return ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 88), children: [
      SearchBar(controller: _search, hintText: 'Tìm kiếm...', elevation: WidgetStateProperty.all(0), leading: const Icon(Icons.search), onChanged: (_) => setState(() {})),
      const SizedBox(height: 8),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final c in [('all', 'Tất cả'), ('pinned', 'Đã ghim'), ..._nbs.map((b) => (b['id'] as String, b['name'] as String))])
            Padding(padding: const EdgeInsets.only(right: 6), child: FilterChip(label: Text(c.$2), selected: active == c.$1, onSelected: (_) => setState(() => _filter = c.$1))),
        ]),
      ),
      if (pinned.isNotEmpty) ...[const Padding(padding: EdgeInsets.all(6), child: Text('Đã ghim')), ...pinned.map(card)],
      if (other.isNotEmpty) ...[const Padding(padding: EdgeInsets.all(6), child: Text('Khác')), ...other.map(card)],
      if (filtered.isEmpty) const Padding(padding: EdgeInsets.all(40), child: Center(child: Text('Chưa có ghi chú.'))),
    ]);
  }

  Widget _nbsTab() {
    final counts = <String, int>{};
    for (final n in _notes) {
      final k = '${n['notebookId']}';
      counts[k] = (counts[k] ?? 0) + 1;
    }
    return ListView(padding: const EdgeInsets.all(12), children: [
      for (final nb in _nbs)
        Card.outlined(
          child: ListTile(
            onTap: () => setState(() { _filter = nb['id']; _tab = 0; }),
            leading: const Icon(Icons.folder_outlined),
            title: Text('${nb['name']}'),
            subtitle: Text('${counts[nb['id']] ?? 0} ghi chú'),
            trailing: nb['isDefault'] == true
                ? const Text('Cố định')
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () => _editNotebook(nb: nb)),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await _confirm('Xóa sổ "${nb['name']}"?', 'Xóa')) {
                          try {
                            await _fb.deleteNotebook(widget.user.uid, nb['id']);
                            if (_filter == nb['id']) setState(() => _filter = 'all');
                          } catch (e) {
                            _toast(e);
                          }
                        }
                      },
                    ),
                  ]),
          ),
        ),
    ]);
  }

  Widget _settingsTab() {
    final errColor = Theme.of(context).colorScheme.error;
    return ListView(padding: const EdgeInsets.all(12), children: [
      Card.outlined(child: ListTile(leading: const CircleAvatar(child: Icon(Icons.person)), title: Text(widget.user.displayName ?? widget.user.email ?? 'Người dùng'), subtitle: Text(widget.user.email ?? ''))),
      Card.outlined(child: SwitchListTile(secondary: const Icon(Icons.dark_mode_outlined), title: const Text('Chế độ tối'), value: widget.isDark, onChanged: widget.onSetDark)),
      Card.outlined(child: ListTile(leading: const Icon(Icons.cloud_done_outlined), title: const Text('Đồng bộ Firebase'), subtitle: Text('${_nbs.length} sổ tay · ${_notes.length} ghi chú'))),
      Card.outlined(
        child: ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('Đăng xuất'),
          onTap: () async {
            if (await _confirm('Đăng xuất?', 'Đăng xuất')) await _fb.signOut();
          },
        ),
      ),
      Card.outlined(
        child: ListTile(
          leading: Icon(Icons.delete_forever_outlined, color: errColor),
          title: Text('Xóa tài khoản', style: TextStyle(color: errColor)),
          subtitle: const Text('Xóa vĩnh viễn tài khoản và toàn bộ ghi chú'),
          onTap: () async {
            if (!await _confirm('Xóa vĩnh viễn tài khoản và toàn bộ dữ liệu?', 'Xóa tài khoản')) return;
            try {
              await _fb.deleteAccount(widget.user);
              await Notify.instance.cancelAll();
            } catch (e) {
              _toast(_fb.authMsg(e));
            }
          },
        ),
      ),
    ]);
  }
}
