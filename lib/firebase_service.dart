import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

const noteColors = <String, int>{
  'default': 0x00000000,
  'yellow': 0xFFFEF7E0,
  'green': 0xFFE6F4EA,
  'blue': 0xFFE8F0FE,
  'rose': 0xFFFCE8E6,
};

String _clip(String s, int n) => s.length > n ? s.substring(0, n) : s;
DateTime toDate(dynamic v) => v is Timestamp ? v.toDate() : (DateTime.tryParse('$v') ?? DateTime.now());

class FirebaseService {
  FirebaseService._();
  static final instance = FirebaseService._();
  static const databaseId = 'ai-studio-32f1365c-45e3-4a79-8755-3abed5750d3a';
  static const defaultNbId = 'nb-default';

  FirebaseAuth get auth => FirebaseAuth.instance;
  FirebaseFirestore get db => FirebaseFirestore.instanceFor(app: Firebase.app(), databaseId: databaseId);

  Future<void> init() async {
    if (Firebase.apps.isEmpty) await Firebase.initializeApp();
    try {
      db.settings = const Settings(persistenceEnabled: true);
    } catch (_) {}
  }

  String authMsg(Object e) => e is FirebaseAuthException
      ? (const {
            'invalid-email': 'Email chưa đúng định dạng.',
            'user-not-found': 'Email hoặc mật khẩu không đúng.',
            'wrong-password': 'Email hoặc mật khẩu không đúng.',
            'invalid-credential': 'Email hoặc mật khẩu không đúng.',
            'email-already-in-use': 'Email này đã được đăng ký.',
            'weak-password': 'Mật khẩu tối thiểu 6 ký tự.',
            'operation-not-allowed': 'Hãy bật Email/Password trong Firebase Console.',
            'network-request-failed': 'Không có kết nối Internet.',
            'too-many-requests': 'Thao tác quá nhanh. Thử lại sau.',
          }[e.code] ??
          e.message ??
          'Lỗi xác thực.')
      : '$e';

  Future<void> signInGoogle() async {
    final g = await GoogleSignIn().signIn();
    if (g == null) return;
    final t = await g.authentication;
    final u = (await auth.signInWithCredential(
      GoogleAuthProvider.credential(accessToken: t.accessToken, idToken: t.idToken),
    )).user;
    if (u?.emailVerified == true) await ensureWorkspace(u!);
  }

  Future<void> signInEmail(String email, String pass) async {
    final u = (await auth.signInWithEmailAndPassword(email: email.trim().toLowerCase(), password: pass)).user!;
    if (u.emailVerified) await ensureWorkspace(u);
  }

  Future<void> registerEmail(String name, String email, String pass) async {
    final u = (await auth.createUserWithEmailAndPassword(email: email.trim().toLowerCase(), password: pass)).user!;
    await u.updateDisplayName(name.trim());
    await u.sendEmailVerification();
    await u.reload();
  }

  Future<User?> reloadUser() async {
    final u = auth.currentUser;
    if (u == null) return null;
    await u.reload();
    final f = auth.currentUser;
    if (f?.emailVerified == true) {
      await f!.getIdToken(true);
      await ensureWorkspace(f);
    }
    return f;
  }

  Future<void> signOut() async {
    try {
      await GoogleSignIn().signOut();
    } catch (_) {}
    await auth.signOut();
  }

  Future<void> _commitChunked(List<DocumentReference<Map<String, dynamic>>> refs) async {
    for (var i = 0; i < refs.length; i += 400) {
      final b = db.batch();
      for (final r in refs.sublist(i, (i + 400).clamp(0, refs.length))) {
        b.delete(r);
      }
      await b.commit();
    }
  }

  Future<void> deleteAccount(User u) async {
    final lastSignIn = u.metadata.lastSignInTime;
    if (lastSignIn != null && DateTime.now().difference(lastSignIn).inMinutes >= 5) {
      throw FirebaseAuthException(
        code: 'requires-recent-login',
        message: 'Vì lý do bảo mật, hãy đăng xuất rồi đăng nhập lại trước khi xóa tài khoản.',
      );
    }
    final uid = u.uid;
    final notesSnap = await _notes(uid).where('ownerId', isEqualTo: uid).limit(200).get();
    final subRefs = <DocumentReference<Map<String, dynamic>>>[];
    final noteRefs = <DocumentReference<Map<String, dynamic>>>[];
    for (final n in notesSnap.docs) {
      final checks = await _checks(uid, n.id).where('ownerId', isEqualTo: uid).limit(200).get();
      final photos = await _photos(uid, n.id).where('ownerId', isEqualTo: uid).limit(20).get();
      subRefs.addAll(checks.docs.map((d) => d.reference));
      subRefs.addAll(photos.docs.map((d) => d.reference));
      noteRefs.add(n.reference);
    }
    await _commitChunked(subRefs);
    await _commitChunked(noteRefs);

    final nbsSnap = await _nbs(uid).where('ownerId', isEqualTo: uid).limit(100).get();
    final finalRefs = <DocumentReference<Map<String, dynamic>>>[
      _profile(uid),
      ...nbsSnap.docs.map((d) => d.reference),
    ];
    await _commitChunked(finalRefs);

    await u.delete();
    try {
      await GoogleSignIn().signOut();
    } catch (_) {}
  }

  DocumentReference<Map<String, dynamic>> _profile(String uid) => db.collection('users').doc(uid).collection('profile').doc('info');
  CollectionReference<Map<String, dynamic>> _nbs(String uid) => db.collection('users').doc(uid).collection('notebooks');
  CollectionReference<Map<String, dynamic>> _notes(String uid) => db.collection('users').doc(uid).collection('notes');
  CollectionReference<Map<String, dynamic>> _checks(String uid, String nid) => _notes(uid).doc(nid).collection('checklist');
  CollectionReference<Map<String, dynamic>> _photos(String uid, String nid) => _notes(uid).doc(nid).collection('photos');

  Future<void> ensureWorkspace(User u) async {
    if (u.emailVerified) {
      try {
        await u.getIdToken(true);
      } catch (_) {}
    }
    final p = await _profile(u.uid).get();
    final nb = await _nbs(u.uid).doc(defaultNbId).get();
    final b = db.batch();
    final now = FieldValue.serverTimestamp();
    if (!p.exists) {
      final n = (u.displayName ?? '').trim();
      b.set(_profile(u.uid), {
        'userId': u.uid,
        'fullName': _clip(n.isNotEmpty ? n : (u.email?.split('@').first ?? 'Người dùng'), 100),
        'email': (u.email ?? 'user@example.com').trim(),
        'darkMode': false,
        'createdAt': now,
        'updatedAt': now,
      });
    }
    if (!nb.exists) {
      b.set(_nbs(u.uid).doc(defaultNbId), {'id': defaultNbId, 'ownerId': u.uid, 'name': 'Ghi chú chung', 'isDefault': true, 'createdAt': now, 'updatedAt': now});
    }
    if (!p.exists || !nb.exists) await b.commit();
  }

  Future<bool?> getDarkMode(String uid) async {
    final v = (await _profile(uid).get()).data()?['darkMode'];
    return v is bool ? v : null;
  }

  Future<void> setDarkMode(String uid, bool dark) =>
      _profile(uid).update({'darkMode': dark, 'updatedAt': FieldValue.serverTimestamp()});

  Stream<List<Map<String, dynamic>>> watchNotebooks(String uid) => _nbs(uid).where('ownerId', isEqualTo: uid).limit(100).snapshots().map(
        (s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList()
          ..sort((a, b) => a['isDefault'] != b['isDefault'] ? ((a['isDefault'] == true) ? -1 : 1) : toDate(a['createdAt']).compareTo(toDate(b['createdAt']))),
      );

  Future<void> saveNotebook(String uid, String name, {String? id}) async {
    final txt = _clip(name.trim(), 80);
    if (txt.isEmpty) return;
    final now = FieldValue.serverTimestamp();
    if (id != null) {
      await _nbs(uid).doc(id).update({'name': txt, 'updatedAt': now});
    } else {
      final nid = 'nb_${DateTime.now().microsecondsSinceEpoch}';
      await _nbs(uid).doc(nid).set({'id': nid, 'ownerId': uid, 'name': txt, 'isDefault': false, 'createdAt': now, 'updatedAt': now});
    }
  }

  Future<void> deleteNotebook(String uid, String id) async {
    if (id == defaultNbId) return;
    final snap = await _notes(uid).where('ownerId', isEqualTo: uid).where('notebookId', isEqualTo: id).limit(200).get();
    final b = db.batch();
    for (final d in snap.docs) {
      b.update(d.reference, {'notebookId': defaultNbId, 'updatedAt': FieldValue.serverTimestamp()});
    }
    b.delete(_nbs(uid).doc(id));
    await b.commit();
  }

  Stream<List<Map<String, dynamic>>> watchNotes(String uid) => _notes(uid).where('ownerId', isEqualTo: uid).limit(200).snapshots().map(
        (s) => s.docs.map((d) => {...d.data(), 'id': d.id}).toList()..sort((a, b) => toDate(b['updatedAt']).compareTo(toDate(a['updatedAt']))),
      );

  Future<List<Map<String, dynamic>>> getChecklist(String uid, String nid) async =>
      ((await _checks(uid, nid).where('ownerId', isEqualTo: uid).limit(200).get()).docs.map((d) => {...d.data(), 'id': d.id}).toList()
        ..sort((a, b) => ((a['sortOrder'] as num?) ?? 0).compareTo((b['sortOrder'] as num?) ?? 0)));

  Future<Map<String, String>> getPhotos(String uid, String nid) async {
    final s = await _photos(uid, nid).where('ownerId', isEqualTo: uid).limit(20).get();
    return {for (final d in s.docs) if (d.data()['dataUrl'] is String) d.id: d.data()['dataUrl'] as String};
  }

  Future<void> saveNote(
    String uid,
    Map<String, dynamic> note,
    List<Map<String, dynamic>> checks, {
    required bool isNew,
    Map<String, String> addPhotos = const {},
    List<String> delPhotos = const [],
  }) async {
    final nid = note['id'] as String;
    final now = FieldValue.serverTimestamp();
    final photos = ((note['photoPaths'] as List?) ?? const []).whereType<String>().where((p) => p.isNotEmpty && p.length <= 2048).take(10).toList();
    final body = {
      'notebookId': note['notebookId'] as String? ?? defaultNbId,
      'title': _clip('${note['title'] ?? ''}', 200),
      'body': _clip('${note['body'] ?? ''}', 20000),
      'color': noteColors.containsKey(note['color']) ? note['color'] : 'default',
      'isPinned': note['isPinned'] == true,
      'reminderAt': _clip('${note['reminderAt'] ?? ''}', 40),
      'photoPaths': photos,
      'checklistDoneCount': checks.where((c) => c['isChecked'] == true).length,
      'checklistTotalCount': checks.length,
      'updatedAt': now,
    };
    final b = db.batch();
    final ref = _notes(uid).doc(nid);
    isNew ? b.set(ref, {'id': nid, 'ownerId': uid, ...body, 'createdAt': now}) : b.update(ref, body);

    for (final e in addPhotos.entries) {
      if (e.value.length <= 700000) b.set(_photos(uid, nid).doc(e.key), {'id': e.key, 'ownerId': uid, 'noteId': nid, 'dataUrl': e.value, 'createdAt': now});
    }
    for (final pid in delPhotos) {
      b.delete(_photos(uid, nid).doc(pid));
    }

    final oldSnap = isNew ? null : await _checks(uid, nid).where('ownerId', isEqualTo: uid).limit(200).get();
    final oldIds = oldSnap?.docs.map((d) => d.id).toSet() ?? <String>{};
    final newIds = checks.map((c) => c['id'] as String).toSet();
    for (final id in oldIds.difference(newIds)) {
      b.delete(_checks(uid, nid).doc(id));
    }
    for (var i = 0; i < checks.length; i++) {
      final c = checks[i];
      final cid = c['id'] as String;
      final t = '${c['text'] ?? ''}'.trim();
      final txt = _clip(t.isEmpty ? 'Mục' : t, 300);
      final cRef = _checks(uid, nid).doc(cid);
      oldIds.contains(cid)
          ? b.update(cRef, {'text': txt, 'isChecked': c['isChecked'] == true, 'sortOrder': i, 'updatedAt': now})
          : b.set(cRef, {'id': cid, 'ownerId': uid, 'noteId': nid, 'text': txt, 'isChecked': c['isChecked'] == true, 'sortOrder': i, 'createdAt': now, 'updatedAt': now});
    }
    await b.commit();
  }

  Future<void> deleteNote(String uid, String nid) async {
    final checks = await _checks(uid, nid).where('ownerId', isEqualTo: uid).limit(200).get();
    final photos = await _photos(uid, nid).where('ownerId', isEqualTo: uid).limit(20).get();
    final b = db.batch();
    for (final d in [...checks.docs, ...photos.docs]) {
      b.delete(d.reference);
    }
    b.delete(_notes(uid).doc(nid));
    await b.commit();
  }
}

class Notify {
  Notify._();
  static final instance = Notify._();
  final _p = FlutterLocalNotificationsPlugin();
  bool _ok = false;

  Future<void> init() async {
    if (_ok) return;
    try {
      tz_data.initializeTimeZones();
      await _p.initialize(const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ));
      _ok = true;
    } catch (_) {}
  }

  Future<void> schedule(String id, String title, String body, String reminderIso) async {
    await cancel(id);
    final at = DateTime.tryParse(reminderIso);
    if (at == null || !at.isAfter(DateTime.now())) return;
    try {
      await init();
      await _p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
      await _p.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.requestPermissions(alert: true, badge: true, sound: true);
      await _p.zonedSchedule(
        id.hashCode & 0x7fffffff,
        title.trim().isEmpty ? 'Nhắc nhở ghi chú' : title.trim(),
        body.trim().isEmpty ? 'Đã đến giờ xem lại ghi chú.' : body.trim(),
        tz.TZDateTime.from(at.toUtc(), tz.UTC),
        const NotificationDetails(android: AndroidNotificationDetails('note_reminders', 'Nhắc nhở ghi chú', importance: Importance.high, priority: Priority.high), iOS: DarwinNotificationDetails()),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
      );
    } catch (_) {}
  }

  Future<void> cancel(String id) async {
    if (!_ok) return;
    try {
      await _p.cancel(id.hashCode & 0x7fffffff);
    } catch (_) {}
  }

  Future<void> cancelAll() async {
    if (!_ok) return;
    try {
      await _p.cancelAll();
    } catch (_) {}
  }
}
