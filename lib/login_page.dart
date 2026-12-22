import 'package:flutter/material.dart';

import 'app_theme.dart';
import 'auth_service.dart';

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

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.of(context).padding.top;
    return Scaffold(
      backgroundColor: kPaper,
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Ink hero: wordmark stage the form card rises into ──
              Container(
                padding: EdgeInsets.fromLTRB(28, topInset + 44, 28, 76),
                decoration: const BoxDecoration(color: kInk),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: const BoxDecoration(
                        color: kOnInkSoft,
                        shape: BoxShape.circle,
                      ),
                      child: const Center(
                        child: Text(
                          'M',
                          style: TextStyle(
                            fontSize: 35,
                            fontWeight: FontWeight.w800,
                            color: kInk,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      _t('Welcome back', 'مرحباً بعودتك'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -1,
                        color: kWhite,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _t(
                        'Sign in to sync your tasks & talk with Milos.',
                        'سجّل الدخول لمزامنة مهامك والتحدث مع ميلوس.',
                      ),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: kOnInk,
                      ),
                    ),
                  ],
                ),
              ),
              // ── Form card, lifted over the hero edge ──
              Transform.translate(
                offset: const Offset(0, -48),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 32),
                  child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                    decoration: BoxDecoration(
                      color: kWhite,
                      borderRadius: BorderRadius.circular(AppRadius.xl),
                      border: Border.all(color: kBorder),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          autocorrect: false,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(
                            labelText: _t('Email', 'البريد الإلكتروني'),
                            prefixIcon: const Icon(
                              Icons.email_outlined,
                              color: kTeal,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        TextField(
                          controller: _passwordCtrl,
                          obscureText: _obscure,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _loading ? null : _submit(),
                          decoration: InputDecoration(
                            labelText: _t('Password', 'كلمة المرور'),
                            prefixIcon: const Icon(
                              Icons.lock_outline_rounded,
                              color: kTeal,
                            ),
                            suffixIcon: IconButton(
                              icon: Icon(
                                _obscure
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                color: kMuted,
                              ),
                              onPressed: () =>
                                  setState(() => _obscure = !_obscure),
                            ),
                          ),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 14),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: kDangerSoft,
                              borderRadius: BorderRadius.circular(
                                AppRadius.sm,
                              ),
                            ),
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: kDanger,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        SizedBox(
                          height: 54,
                          child: FilledButton(
                            onPressed: _loading ? null : _submit,
                            child: _loading
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(_t('Sign in', 'تسجيل الدخول')),
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextButton(
                          onPressed: () =>
                              setState(() => _showServer = !_showServer),
                          child: Text(
                            _showServer
                                ? _t('Hide server URL', 'إخفاء رابط الخادم')
                                : _t('Server URL', 'رابط الخادم'),
                            style: const TextStyle(
                              fontSize: 12,
                              color: kMuted,
                            ),
                          ),
                        ),
                        if (_showServer)
                          TextField(
                            controller: _serverCtrl,
                            autocorrect: false,
                            keyboardType: TextInputType.url,
                            decoration: InputDecoration(
                              hintText: AuthStore.defaultServerUrl,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
