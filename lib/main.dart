import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_screen.dart';
import 'firebase_service.dart';
import 'home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Notify.instance.init();
  var dark = false;
  String? err;
  try {
    dark = (await SharedPreferences.getInstance()).getBool('is_dark_mode') ?? false;
  } catch (_) {}
  try {
    await FirebaseService.instance.init();
  } catch (e) {
    err = '$e';
  }
  runApp(PocketNotesApp(initialDark: dark, initError: err));
}

class PocketNotesApp extends StatefulWidget {
  final bool initialDark;
  final String? initError;
  const PocketNotesApp({super.key, this.initialDark = false, this.initError});

  @override
  State<PocketNotesApp> createState() => _PocketNotesAppState();
}

class _PocketNotesAppState extends State<PocketNotesApp> {
  late bool _dark = widget.initialDark;
  late String? _err = widget.initError;

  Future<void> _setDark(bool v) async {
    setState(() => _dark = v);
    try {
      (await SharedPreferences.getInstance()).setBool('is_dark_mode', v);
    } catch (_) {}
    final u = _err == null ? FirebaseService.instance.auth.currentUser : null;
    if (u?.emailVerified == true) {
      try {
        await FirebaseService.instance.setDarkMode(u!.uid, v);
      } catch (_) {}
    }
  }

  Widget _notice(IconData icon, String title, String msg, List<Widget> actions) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(icon, size: 52),
                const SizedBox(height: 12),
                Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
                const SizedBox(height: 10),
                SelectableText(msg, textAlign: TextAlign.center),
                const SizedBox(height: 20),
                ...actions,
              ],
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sổ Tay Ghi Chú',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF4F378A), brightness: Brightness.light),
      darkTheme: ThemeData(colorSchemeSeed: const Color(0xFF4F378A), brightness: Brightness.dark),
      themeMode: _dark ? ThemeMode.dark : ThemeMode.light,
      home: _err != null
          ? _notice(Icons.cloud_off_outlined, 'Chưa kết nối được Firebase', _err!, [
              FilledButton(
                onPressed: () async {
                  try {
                    await FirebaseService.instance.init();
                    if (mounted) setState(() => _err = null);
                  } catch (e) {
                    if (mounted) setState(() => _err = '$e');
                  }
                },
                child: const Text('Thử lại'),
              ),
            ])
          : StreamBuilder<User?>(
              stream: FirebaseService.instance.auth.authStateChanges(),
              builder: (_, s) {
                if (s.hasError) return _notice(Icons.error_outline, 'Lỗi', '${s.error}', [FilledButton(onPressed: () => setState(() {}), child: const Text('Thử lại'))]);
                if (s.connectionState == ConnectionState.waiting) return const Scaffold(body: Center(child: CircularProgressIndicator()));
                final u = s.data;
                if (u == null) return AuthScreen(isDark: _dark, onToggleTheme: () => _setDark(!_dark));
                if (!u.emailVerified) {
                  return _VerifyGate(
                    email: u.email ?? '',
                    onDone: () => setState(() {}),
                  );
                }
                return HomeScreen(key: ValueKey(u.uid), user: u, isDark: _dark, onSetDark: _setDark);
              },
            ),
    );
  }
}

class _VerifyGate extends StatefulWidget {
  final String email;
  final VoidCallback onDone;
  const _VerifyGate({required this.email, required this.onDone});

  @override
  State<_VerifyGate> createState() => _VerifyGateState();
}

class _VerifyGateState extends State<_VerifyGate> {
  String _msg = '';
  bool _busy = false;

  Future<void> _run(Future<void> Function() fn) async {
    setState(() => _busy = true);
    try {
      await fn();
    } catch (e) {
      if (mounted) setState(() => _msg = FirebaseService.instance.authMsg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.mark_email_unread_outlined, size: 52),
                const SizedBox(height: 12),
                const Text('Xác nhận email', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Text('Mở liên kết gửi tới ${widget.email} rồi quay lại.', textAlign: TextAlign.center),
                if (_msg.isNotEmpty) ...[const SizedBox(height: 10), Text(_msg, textAlign: TextAlign.center)],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            final f = await FirebaseService.instance.reloadUser();
                            f?.emailVerified == true ? widget.onDone() : setState(() => _msg = 'Chưa xác nhận email.');
                          }),
                  child: const Text('Tôi đã xác nhận'),
                ),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                            await FirebaseService.instance.auth.currentUser?.sendEmailVerification();
                            if (mounted) setState(() => _msg = 'Đã gửi lại email.');
                          }),
                  child: const Text('Gửi lại email'),
                ),
                TextButton(onPressed: FirebaseService.instance.signOut, child: const Text('Đăng xuất')),
              ],
            ),
          ),
        ),
      );
}
