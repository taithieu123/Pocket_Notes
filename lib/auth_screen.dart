import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'firebase_service.dart';

class AuthScreen extends StatefulWidget {
  final bool isDark;
  final VoidCallback onToggleTheme;
  const AuthScreen({super.key, required this.isDark, required this.onToggleTheme});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _email = TextEditingController(), _pass = TextEditingController();
  bool _reg = false, _hide = true, _busy = false;
  String? _err;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _go(Future<void> Function() fn) async {
    setState(() { _busy = true; _err = null; });
    try {
      await fn();
    } catch (e) {
      if (mounted) setState(() => _err = FirebaseService.instance.authMsg(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(actions: [IconButton(onPressed: widget.onToggleTheme, icon: Icon(widget.isDark ? Icons.light_mode : Icons.dark_mode))]),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_reg ? 'Đăng ký' : 'Đăng nhập', style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 16),
                  if (_err != null) ...[
                    MaterialBanner(content: Text(_err!), backgroundColor: s.errorContainer, actions: [TextButton(onPressed: () => setState(() => _err = null), child: const Text('Đóng'))]),
                    const SizedBox(height: 12),
                  ],
                  if (_reg) ...[
                    TextFormField(controller: _name, decoration: const InputDecoration(labelText: 'Họ và tên', prefixIcon: Icon(Icons.person_outline), border: OutlineInputBorder()), validator: (v) => (v?.trim().isEmpty ?? true) ? 'Nhập họ tên' : null),
                    const SizedBox(height: 12),
                  ],
                  TextFormField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email', prefixIcon: Icon(Icons.mail_outline), border: OutlineInputBorder()), validator: (v) => (v?.contains('@') ?? false) ? null : 'Email không hợp lệ'),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _pass,
                    obscureText: _hide,
                    decoration: InputDecoration(
                      labelText: 'Mật khẩu',
                      prefixIcon: const Icon(Icons.lock_outline),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(onPressed: () => setState(() => _hide = !_hide), icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined)),
                    ),
                    validator: (v) => (v ?? '').length < 6 ? 'Tối thiểu 6 ký tự' : null,
                  ),
                  if (_reg) ...[
                    const SizedBox(height: 12),
                    TextFormField(obscureText: _hide, decoration: const InputDecoration(labelText: 'Nhập lại mật khẩu', prefixIcon: Icon(Icons.lock_reset_outlined), border: OutlineInputBorder()), validator: (v) => v != _pass.text ? 'Không khớp' : null),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _busy ? null : () {
                      if (_form.currentState?.validate() ?? false) {
                        _go(() => _reg ? FirebaseService.instance.registerEmail(_name.text, _email.text, _pass.text) : FirebaseService.instance.signInEmail(_email.text, _pass.text));
                      }
                    },
                    child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(_reg ? 'Đăng ký' : 'Đăng nhập'),
                  ),
                  if (!_reg && defaultTargetPlatform != TargetPlatform.iOS)
                    OutlinedButton.icon(onPressed: _busy ? null : () => _go(FirebaseService.instance.signInGoogle), icon: const Icon(Icons.account_circle_outlined), label: const Text('Đăng nhập Google')),
                  TextButton(onPressed: () => setState(() { _reg = !_reg; _err = null; }), child: Text(_reg ? 'Đã có tài khoản? Đăng nhập' : 'Chưa có tài khoản? Đăng ký')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
