import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'auth_service.dart';
import 'auth_ui.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    required this.arabic,
    required this.onLoggedIn,
  });

  final bool arabic;
  final VoidCallback onLoggedIn;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _serverCtrl = TextEditingController();

  bool _loading = false;
  bool _obscure = true;
  bool _showServer = false;
  String? _error;

  String _t(String en, String ar) => widget.arabic ? ar : en;

  @override
  void initState() {
    super.initState();
    AuthStore.loadServerUrl().then((url) {
      if (mounted) _serverCtrl.text = url;
    });
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _serverCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;
    if (email.isEmpty || password.isEmpty) {
      setState(() {
        _error = _t(
          'Enter both email and password.',
          'أدخل البريد الإلكتروني وكلمة المرور.',
        );
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      if (_serverCtrl.text.trim().isNotEmpty) {
        await AuthStore.saveServerUrl(_serverCtrl.text);
      }
      await ApiClient.login(email: email, password: password);
      if (mounted) widget.onLoggedIn();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  InputDecoration _inputDecoration({
    required String label,
    String? hint,
    Widget? prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: kPaper,
      isDense: false,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 18,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    final textDirection = widget.arabic
        ? TextDirection.rtl
        : TextDirection.ltr;

    return AuthLayout(
      hero: AuthHero(
        topInset: topInset,
        title: _t('Welcome back', 'مرحباً بعودتك'),
        subtitle: _t(
          'Sign in to sync your tasks & talk with Milos.',
          'سجّل الدخول لمزامنة مهامك والتحدث مع ميلوس.',
        ),
        subtitleDirection: textDirection,
        arabicTitle: widget.arabic,
      ),
      form: Container(
        padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
        decoration: BoxDecoration(
          color: kWhite,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: kBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _t('ACCOUNT ACCESS', 'الوصول إلى الحساب'),
              textDirection: textDirection,
              style: AppText.overline.copyWith(color: kTealInk),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              textInputAction: TextInputAction.next,
              decoration: _inputDecoration(
                label: _t('Email', 'البريد الإلكتروني'),
                hint: _t('you@example.com', 'name@example.com'),
                prefixIcon: const Icon(
                  Icons.email_outlined,
                  color: kTealInk,
                ),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _passwordCtrl,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _loading ? null : _submit(),
              decoration: _inputDecoration(
                label: _t('Password', 'كلمة المرور'),
                hint: _t('Enter your password', 'أدخل كلمة المرور'),
                prefixIcon: const Icon(
                  Icons.lock_outline_rounded,
                  color: kTealInk,
                ),
                suffixIcon: IconButton(
                  tooltip: _t(
                    _obscure ? 'Show password' : 'Hide password',
                    _obscure ? 'إظهار كلمة المرور' : 'إخفاء كلمة المرور',
                  ),
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                    color: kMuted,
                  ),
                  onPressed: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: kDangerSoft,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  textDirection: textDirection,
                  children: [
                    const Icon(
                      Icons.error_outline_rounded,
                      color: kDanger,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error!,
                        textDirection: textDirection,
                        style: const TextStyle(
                          fontSize: 12,
                          height: 1.4,
                          fontWeight: FontWeight.w700,
                          color: kDanger,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 20),
            SizedBox(
              height: 56,
              child: FilledButton(
                onPressed: _loading ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: kTeal,
                  foregroundColor: kInk,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                child: _loading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: kInk,
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_t('Sign in', 'تسجيل الدخول')),
                          const SizedBox(width: 8),
                          Icon(
                            widget.arabic
                                ? Icons.arrow_back_rounded
                                : Icons.arrow_forward_rounded,
                            size: 19,
                          ),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 10),
            Divider(color: kBorder),
            TextButton.icon(
              onPressed: () => setState(() => _showServer = !_showServer),
              icon: Icon(
                _showServer
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.dns_outlined,
                size: 18,
              ),
              label: Text(
                _showServer
                    ? _t('Hide server URL', 'إخفاء رابط الخادم')
                    : _t('Server URL', 'رابط الخادم'),
              ),
              style: TextButton.styleFrom(
                foregroundColor: kMuted,
                textStyle: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (_showServer) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _serverCtrl,
                autocorrect: false,
                keyboardType: TextInputType.url,
                decoration: _inputDecoration(
                  label: _t('Server address', 'عنوان الخادم'),
                  hint: AuthStore.defaultServerUrl,
                  prefixIcon: const Icon(
                    Icons.dns_outlined,
                    color: kTealInk,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
