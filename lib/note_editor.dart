import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

import 'firebase_service.dart';

class NoteEditorScreen extends StatefulWidget {
  final String uid;
  final List<Map<String, dynamic>> notebooks;
  final Map<String, dynamic>? note;
  final String? defaultNbId;
  final Future<void> Function(Map<String, dynamic> n, List<Map<String, dynamic>> checks, bool isNew, {Map<String, String> addPhotos, List<String> delPhotos}) onSave;
  final Future<void> Function(String id) onDelete;

  const NoteEditorScreen({super.key, required this.uid, required this.notebooks, this.note, this.defaultNbId, required this.onSave, required this.onDelete});

  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> {
  final _picker = ImagePicker();
  final _newItem = TextEditingController();
  late final TextEditingController _title, _body;
  late final String _id;
  late String _nbId, _color, _reminder;
  late bool _pinned;
  late List<String> _photos;
  List<Map<String, dynamic>> _checks = [];
  final _photoData = <String, String>{}, _addPhotos = <String, String>{};
  final _delPhotos = <String>[];
  bool _deleted = false, _saved = false, _busyPhoto = false;

  bool get _isNew => widget.note == null;

  @override
  void initState() {
    super.initState();
    final n = widget.note;
    _id = n?['id'] as String? ?? 'note_${DateTime.now().microsecondsSinceEpoch}';
    _title = TextEditingController(text: n?['title'] as String? ?? '');
    _body = TextEditingController(text: n?['body'] as String? ?? '');
    _nbId = n?['notebookId'] as String? ?? widget.defaultNbId ?? widget.notebooks.first['id'] as String;
    _color = n?['color'] as String? ?? 'default';
    _reminder = n?['reminderAt'] as String? ?? '';
    _pinned = n?['isPinned'] == true;
    _photos = ((n?['photoPaths'] as List?) ?? const []).whereType<String>().toList();
    if (!_isNew) _load();
  }

  Future<void> _load() async {
    try {
      final res = await Future.wait([FirebaseService.instance.getChecklist(widget.uid, _id), FirebaseService.instance.getPhotos(widget.uid, _id)]);
      if (!mounted) return;
      setState(() {
        _checks = res[0] as List<Map<String, dynamic>>;
        _photoData.addAll(res[1] as Map<String, String>);
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _newItem.dispose();
    super.dispose();
  }

  void _save({bool close = false}) {
    if (_isNew && _title.text.trim().isEmpty && _body.text.trim().isEmpty && _checks.isEmpty && _photos.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Nhập nội dung trước khi lưu.')));
      return;
    }
    final add = Map<String, String>.from(_addPhotos);
    final del = List<String>.from(_delPhotos);
    _addPhotos.clear();
    _delPhotos.clear();
    widget.onSave(
      {
        'id': _id,
        'notebookId': _nbId,
        'title': _isNew && _title.text.trim().isEmpty ? 'Ghi chú mới' : _title.text.trim(),
        'body': _body.text.trim(),
        'color': _color,
        'isPinned': _pinned,
        'reminderAt': _reminder,
        'photoPaths': _photos,
      },
      _checks,
      _isNew,
      addPhotos: add,
      delPhotos: del,
    );
    if (close && mounted) {
      _saved = true;
      Navigator.pop(context);
    }
  }

  Future<void> _pickPhoto() async {
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Camera'), onTap: () => Navigator.pop(c, ImageSource.camera)),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Thư viện ảnh'), onTap: () => Navigator.pop(c, ImageSource.gallery)),
        ]),
      ),
    );
    if (src == null || !mounted || _photos.length >= 10) return;
    setState(() => _busyPhoto = true);
    try {
      final f = await _picker.pickImage(source: src, imageQuality: 55, maxWidth: 800, maxHeight: 800);
      if (f == null || !mounted) return;
      final url = 'data:image/jpeg;base64,${base64Encode(await f.readAsBytes())}';
      if (url.length > 700000) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Ảnh quá lớn, chọn ảnh nhẹ hơn.')));
        return;
      }
      final pid = 'ph_${DateTime.now().microsecondsSinceEpoch}';
      setState(() { _photoData[pid] = url; _addPhotos[pid] = url; _photos.add('fs:$pid'); });
      if (!_isNew) _save();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Không mở được camera / thư viện.')));
    } finally {
      if (mounted) setState(() => _busyPhoto = false);
    }
  }

  void _delPhoto(int i) {
    final p = _photos[i];
    setState(() {
      _photos.removeAt(i);
      if (p.startsWith('fs:')) {
        final id = p.substring(3);
        _photoData.remove(id);
        if (_addPhotos.remove(id) == null) _delPhotos.add(id);
      }
    });
    if (!_isNew) _save();
  }

  Widget _img(String p, {BoxFit fit = BoxFit.cover, double? s}) {
    if (p.startsWith('fs:')) {
      final raw = _photoData[p.substring(3)];
      return raw == null ? SizedBox(width: s, height: s, child: const Center(child: CircularProgressIndicator(strokeWidth: 2))) : Image.memory(base64Decode(raw.split(',').last), width: s, height: s, fit: fit);
    }
    return p.startsWith('http') ? Image.network(p, width: s, height: s, fit: fit) : Image.file(File(p), width: s, height: s, fit: fit);
  }

  Future<void> _pickReminder() async {
    final now = DateTime.now(), cur = DateTime.tryParse(_reminder);
    final d = await showDatePicker(context: context, initialDate: cur ?? now.add(const Duration(days: 1)), firstDate: now, lastDate: DateTime(2100));
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: cur != null ? TimeOfDay.fromDateTime(cur) : const TimeOfDay(hour: 8, minute: 0));
    if (t == null || !mounted) return;
    setState(() => _reminder = DateTime(d.year, d.month, d.day, t.hour, t.minute).toIso8601String());
    if (!_isNew) _save();
  }

  void _addCheck() {
    final txt = _newItem.text.trim();
    if (txt.isEmpty) return;
    setState(() {
      _checks.add({'id': 'chk_${DateTime.now().microsecondsSinceEpoch}', 'noteId': _id, 'text': txt, 'isChecked': false});
      _newItem.clear();
    });
    if (!_isNew) _save();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pastel = _color != 'default';
    final bg = pastel ? Color(noteColors[_color]!) : cs.surface;
    final fg = pastel ? const Color(0xFF1D1B20) : cs.onSurface;
    final rem = DateTime.tryParse(_reminder);

    return PopScope(
      onPopInvokedWithResult: (pop, _) { if (pop && !_isNew && !_deleted && !_saved) _save(); },
      child: Scaffold(
        backgroundColor: bg,
        appBar: AppBar(
          backgroundColor: bg,
          foregroundColor: fg,
          title: _isNew ? const Text('Ghi chú mới') : null,
          actions: [
            IconButton(icon: Icon(_pinned ? Icons.push_pin : Icons.push_pin_outlined), onPressed: () { setState(() => _pinned = !_pinned); if (!_isNew) _save(); }),
            IconButton(icon: const Icon(Icons.alarm), onPressed: _pickReminder),
            if (!_isNew) ...[
              Builder(
                builder: (btnCtx) => IconButton(
                  icon: const Icon(Icons.share),
                  onPressed: () {
                    final box = btnCtx.findRenderObject() as RenderBox?;
                    final origin = box != null ? box.localToGlobal(Offset.zero) & box.size : null;
                    Share.share(
                      [_title.text, _body.text, ..._checks.map((c) => '${c['isChecked'] == true ? "[x]" : "[ ]"} ${c['text']}')]
                          .where((e) => e.trim().isNotEmpty)
                          .join('\n'),
                      sharePositionOrigin: origin,
                    );
                  },
                ),
              ),
              IconButton(
                icon: Icon(Icons.delete_outline, color: cs.error),
                onPressed: () async {
                  final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: const Text('Xóa ghi chú?'), actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Hủy')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Xóa'))]));
                  if (ok == true && mounted) { _deleted = true; await widget.onDelete(_id); if (mounted) Navigator.pop(context); }
                },
              ),
            ],
            Padding(padding: const EdgeInsets.only(right: 8), child: FilledButton(onPressed: () => _save(close: true), child: const Text('Lưu'))),
          ],
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          DropdownButtonFormField<String>(
            value: _nbId,
            decoration: const InputDecoration(labelText: 'Sổ tay', border: OutlineInputBorder()),
            items: widget.notebooks.map((nb) => DropdownMenuItem(value: nb['id'] as String, child: Text('${nb['name']}'))).toList(),
            onChanged: (v) { if (v != null) { setState(() => _nbId = v); if (!_isNew) _save(); } },
          ),
          TextField(controller: _title, style: TextStyle(color: fg, fontSize: 22), decoration: InputDecoration(hintText: 'Tiêu đề', hintStyle: TextStyle(color: fg.withValues(alpha: 0.5)), border: InputBorder.none)),
          TextField(controller: _body, maxLines: null, minLines: 4, style: TextStyle(color: fg), decoration: InputDecoration(hintText: 'Nội dung...', hintStyle: TextStyle(color: fg.withValues(alpha: 0.5)), border: InputBorder.none)),
          Card.outlined(
            child: Column(children: [
              for (var i = 0; i < _checks.length; i++)
                CheckboxListTile(
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _checks[i]['isChecked'] == true,
                  title: Text('${_checks[i]['text']}', style: TextStyle(decoration: _checks[i]['isChecked'] == true ? TextDecoration.lineThrough : null)),
                  secondary: IconButton(icon: const Icon(Icons.close), onPressed: () { setState(() => _checks.removeAt(i)); if (!_isNew) _save(); }),
                  onChanged: (v) { setState(() => _checks[i]['isChecked'] = v ?? false); if (!_isNew) _save(); },
                ),
              ListTile(title: TextField(controller: _newItem, decoration: const InputDecoration(hintText: 'Thêm mục checklist...', border: InputBorder.none), onSubmitted: (_) => _addCheck()), trailing: IconButton(icon: const Icon(Icons.add), onPressed: _addCheck)),
            ]),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            ActionChip(avatar: _busyPhoto ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.photo_camera_outlined, size: 18), label: Text('Ảnh (${_photos.length})'), onPressed: _busyPhoto ? null : _pickPhoto),
            rem == null
                ? ActionChip(avatar: const Icon(Icons.alarm_add_outlined, size: 18), label: const Text('Nhắc giờ'), onPressed: _pickReminder)
                : InputChip(avatar: const Icon(Icons.alarm, size: 18), label: Text(DateFormat('HH:mm dd/MM').format(rem)), onPressed: _pickReminder, onDeleted: () { setState(() => _reminder = ''); if (!_isNew) _save(); }),
          ]),
          if (_photos.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (var i = 0; i < _photos.length; i++)
                Stack(children: [
                  GestureDetector(
                    onTap: () => showDialog(context: context, builder: (c) => Dialog.fullscreen(backgroundColor: Colors.black, child: Stack(children: [Center(child: _img(_photos[i], fit: BoxFit.contain)), Positioned(top: 16, left: 16, child: FilledButton.icon(onPressed: () { Navigator.pop(c); _delPhoto(i); }, icon: const Icon(Icons.delete_outline), label: const Text('Xóa'))), Positioned(top: 16, right: 16, child: IconButton.filled(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)))]))),
                    child: ClipRRect(borderRadius: BorderRadius.circular(8), child: _img(_photos[i], s: 90)),
                  ),
                  Positioned(top: 2, right: 2, child: GestureDetector(onTap: () => _delPhoto(i), child: const CircleAvatar(radius: 10, backgroundColor: Colors.black54, child: Icon(Icons.close, size: 12, color: Colors.white)))),
                ]),
            ]),
          ],
        ]),
        bottomNavigationBar: BottomAppBar(
          child: Row(children: noteColors.entries.map((e) => IconButton(onPressed: () { setState(() => _color = e.key); if (!_isNew) _save(); }, icon: CircleAvatar(radius: 13, backgroundColor: e.key == 'default' ? cs.surfaceContainerHighest : Color(e.value), child: _color == e.key ? Icon(Icons.check, size: 14, color: e.key == 'default' ? cs.onSurface : Colors.black) : null))).toList()),
        ),
      ),
    );
  }
}
