import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/auth.dart';
import '../core/env.dart';
import '../core/profile.dart';
import '../core/theme.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _signUp = false;
  bool _busy = false;
  bool _hide = true;
  String? _error;
  String? _info;

  static const _ink = Color(0xFF090D16);
  static const _panel = Color(0xFF111827);
  static const _line = Color(0xFF29354A);
  static const _violet = Color(0xFFAAB7FF);
  static const _mint = Color(0xFF83D9D7);

  @override
  void initState() {
    super.initState();
    if (Env.hasSupabase) {
      Supabase.instance.client.auth.onAuthStateChange.listen((data) async {
        if (data.session != null && mounted) {
          final need = await Profile.needsOnboarding();
          if (!mounted) return;
          context.go(need ? '/onboarding' : '/chat');
        }
      });
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  String _friendly(String err) {
    final e = err.toLowerCase();
    if (e.contains('failed host lookup') || e.contains('socketexception')) {
      return 'Cannot reach Supabase. Check your internet connection and app configuration.';
    }
    if (e.contains('email not confirmed')) {
      return 'Confirm your email first, then sign in.';
    }
    return err;
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    final err = _signUp
        ? await Auth.signUp(
            name: _name.text,
            email: _email.text,
            password: _password.text,
          )
        : await Auth.signIn(
            email: _email.text,
            password: _password.text,
          );
    if (!mounted) return;
    if (err != null) {
      final confirm = err.toLowerCase().contains('check your email');
      setState(() {
        _busy = false;
        if (confirm) {
          _info = err;
        } else {
          _error = _friendly(err);
        }
      });
      return;
    }
    final need = await Profile.needsOnboarding();
    if (!mounted) return;
    context.go(need ? '/onboarding' : '/chat');
  }

  Future<void> _google() async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    final err = await Auth.signInWithGoogle();
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _busy = false;
        _error = _friendly(err);
      });
      return;
    }
    setState(() {
      _busy = false;
      _info = 'Finish Google sign-in in the browser, then return here.';
    });
  }

  InputDecoration _fieldDecoration({
    required String label,
    required String hint,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: const Color(0xFF0B111D),
      labelStyle: const TextStyle(color: Color(0xFFB7C1D6), fontSize: 12),
      hintStyle: const TextStyle(color: Color(0xFF65728A), fontSize: 13),
      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _violet, width: 1.3),
      ),
    );
  }

  Widget _brandPanel({required bool compact}) {
    final features = [
      ('01', 'Plan and create', 'Turn a rough idea into a clear next step.'),
      ('02', 'Use your tools', 'Keep code, files and workflows close.'),
      ('03', 'Run it locally', 'Connect a model running on your own computer.'),
    ];
    return Container(
      padding: EdgeInsets.all(compact ? 23 : 42),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF182543), Color(0xFF0D172B), Color(0xFF101A2A)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: const LinearGradient(colors: [_violet, _mint]),
                ),
                child: const Center(
                  child: Text(
                    'JX',
                    style: TextStyle(
                      color: _ink,
                      fontWeight: FontWeight.w900,
                      fontSize: 15,
                      letterSpacing: -1,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('JagX AI',
                      style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
                  SizedBox(height: 3),
                  Text('BY JAGX & JRILICENSE',
                      style: TextStyle(color: Color(0xFFA5B4D6), fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1.3)),
                ],
              ),
            ],
          ),
          SizedBox(height: compact ? 25 : 70),
          const Text(
            'INTELLIGENCE, IN YOUR HANDS',
            style: TextStyle(color: _violet, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 2),
          ),
          const SizedBox(height: 15),
          Text(
            'Think clearly.\nBuild boldly.',
            style: TextStyle(
              color: const Color(0xFFF4F6FF),
              fontSize: compact ? 35 : 49,
              height: 1.03,
              fontWeight: FontWeight.w800,
              letterSpacing: -1.8,
            ),
          ),
          const SizedBox(height: 13),
          const Text(
            'One intelligent workspace for research, writing, code and the work that moves your ideas forward.',
            style: TextStyle(color: Color(0xFFB6C0D5), fontSize: 13, height: 1.75),
          ),
          SizedBox(height: compact ? 22 : 34),
          ...features.map((feature) => Container(
                margin: const EdgeInsets.only(bottom: 9),
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .035),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: .09)),
                ),
                child: Row(
                  children: [
                    Text(feature.$1,
                        style: const TextStyle(color: _violet, fontSize: 10, fontWeight: FontWeight.w800)),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(feature.$2,
                              style: const TextStyle(color: Color(0xFFEAF0FF), fontSize: 11, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 3),
                          Text(feature.$3,
                              style: const TextStyle(color: Color(0xFF9EABC5), fontSize: 10, height: 1.4)),
                        ],
                      ),
                    ),
                  ],
                ),
              )),
          const SizedBox(height: 10),
          Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(color: _mint, shape: BoxShape.circle),
              ),
              const SizedBox(width: 9),
              const Text(
                'LOCAL-FIRST WORKSPACE  /  YOUR WORK, YOUR CONTROL',
                style: TextStyle(color: Color(0xFF9AA8C5), fontSize: 8, fontWeight: FontWeight.w800, letterSpacing: .8),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _authPanel() {
    final inputText = const TextStyle(color: Color(0xFFF0F3FC), fontSize: 13);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 30),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomRight,
          colors: [Color(0xFF121A29), Color(0xFF0B0F18)],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('YOUR JAGX WORKSPACE',
                    style: TextStyle(color: Color(0xFF7F8DA8), fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1.4)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF12302F),
                  border: Border.all(color: const Color(0xFF285D58)),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text('SECURE ACCESS',
                    style: TextStyle(color: _mint, fontSize: 8, fontWeight: FontWeight.w800, letterSpacing: .8)),
              ),
            ],
          ),
          const SizedBox(height: 32),
          Text(
            _signUp ? 'GET STARTED' : 'WELCOME BACK',
            style: const TextStyle(color: _violet, fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 1.8),
          ),
          const SizedBox(height: 10),
          Text(
            _signUp ? 'Create your account' : 'Sign in to JagX',
            style: const TextStyle(color: Color(0xFFF1F4FC), fontSize: 27, fontWeight: FontWeight.w800, letterSpacing: -1),
          ),
          const SizedBox(height: 7),
          Text(
            _signUp ? 'Set up your workspace and start creating.' : 'Pick up where your ideas left off.',
            style: const TextStyle(color: Color(0xFF98A5BC), fontSize: 12, height: 1.6),
          ),
          if (Env.hasSupabase) ...[
            const SizedBox(height: 23),
            SizedBox(
              height: 46,
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _google,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFE8EDFA),
                  side: const BorderSide(color: _line),
                  backgroundColor: const Color(0xFF141D2C),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                ),
                icon: const Icon(Icons.g_mobiledata_rounded, size: 25),
                label: const Text('Continue with Google',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              ),
            ),
            const SizedBox(height: 19),
            const Row(
              children: [
                Expanded(child: Divider(color: _line)),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 11),
                  child: Text('OR USE EMAIL',
                      style: TextStyle(color: Color(0xFF75829B), fontSize: 8, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
                ),
                Expanded(child: Divider(color: _line)),
              ],
            ),
          ] else ...[
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: const Color(0xFF382B18),
                border: Border.all(color: const Color(0xFF76582A)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'Authentication is not configured in this build. Add the Supabase project settings before signing in.',
                style: TextStyle(color: Color(0xFFFFD58D), fontSize: 10, height: 1.5),
              ),
            ),
          ],
          if (_signUp) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              enabled: !_busy,
              style: inputText,
              textCapitalization: TextCapitalization.words,
              decoration: _fieldDecoration(label: 'Full name', hint: 'Your name'),
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _email,
            enabled: !_busy,
            style: inputText,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.email],
            decoration: _fieldDecoration(label: 'Email address', hint: 'you@example.com'),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _password,
            enabled: !_busy,
            style: inputText,
            obscureText: _hide,
            autofillHints: [_signUp ? AutofillHints.newPassword : AutofillHints.password],
            onSubmitted: (_) => _busy || !Env.hasSupabase ? null : _submit(),
            decoration: _fieldDecoration(
              label: 'Password',
              hint: _signUp ? 'At least 6 characters' : 'Enter your password',
              suffixIcon: IconButton(
                tooltip: _hide ? 'Show password' : 'Hide password',
                icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                    color: const Color(0xFF9BA8C1), size: 19),
                onPressed: () => setState(() => _hide = !_hide),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 13),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: const Color(0xFF351D29),
                border: Border.all(color: const Color(0xFF7D3448)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(_error!,
                  style: const TextStyle(color: Color(0xFFFFA7B6), fontSize: 11, height: 1.5)),
            ),
          ],
          if (_info != null) ...[
            const SizedBox(height: 13),
            Container(
              padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: const Color(0xFF15302E),
                border: Border.all(color: const Color(0xFF28645E)),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(_info!,
                  style: const TextStyle(color: Color(0xFF9DE6D9), fontSize: 11, height: 1.5)),
            ),
          ],
          const SizedBox(height: 19),
          SizedBox(
            height: 49,
            child: FilledButton(
              onPressed: _busy || !Env.hasSupabase ? null : _submit,
              style: FilledButton.styleFrom(
                backgroundColor: _violet,
                foregroundColor: _ink,
                disabledBackgroundColor: const Color(0xFF3B4355),
                disabledForegroundColor: const Color(0xFF8993A8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
              ),
              child: _busy
                  ? const SizedBox(
                      width: 19,
                      height: 19,
                      child: CircularProgressIndicator(strokeWidth: 2, color: _ink),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(_signUp ? 'Create JagX account' : 'Sign in to JagX',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
                        const SizedBox(width: 10),
                        const Icon(Icons.arrow_outward_rounded, size: 16),
                      ],
                    ),
            ),
          ),
          const SizedBox(height: 17),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                _signUp ? 'Already have an account? ' : 'New to JagX AI? ',
                style: const TextStyle(color: Color(0xFF8995AA), fontSize: 11),
              ),
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                          _signUp = !_signUp;
                          _error = null;
                          _info = null;
                        }),
                style: TextButton.styleFrom(
                  foregroundColor: _violet,
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  _signUp ? 'Sign in instead' : 'Create an account',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Text(
            'Your account is verified by JagX authentication. Your AI model can run locally on your own machine.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF77839B), fontSize: 9, height: 1.6),
          ),
          const SizedBox(height: 19),
          const Divider(color: _line, height: 1),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(
                onPressed: () => context.push('/terms'),
                child: const Text('Terms', style: TextStyle(color: Color(0xFF8793A9), fontSize: 10)),
              ),
              const Text('·', style: TextStyle(color: Color(0xFF64718A), fontSize: 10)),
              TextButton(
                onPressed: () => context.push('/privacy'),
                child: const Text('Privacy', style: TextStyle(color: Color(0xFF8793A9), fontSize: 10)),
              ),
            ],
          ),
          const Center(
            child: Text('JAGX AI · BY JAGX & JRILICENSE',
                style: TextStyle(color: Color(0xFF64718A), fontSize: 8, fontWeight: FontWeight.w800, letterSpacing: 1)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _ink,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 800;
            final content = Container(
              width: constraints.maxWidth,
              constraints: BoxConstraints(maxWidth: 1060, minHeight: wide ? 650 : 0),
              decoration: BoxDecoration(
                color: _panel,
                borderRadius: BorderRadius.circular(wide ? 24 : 18),
                border: Border.all(color: const Color(0xFF293246)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .32),
                    blurRadius: 42,
                    offset: const Offset(0, 20),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _brandPanel(compact: false)),
                        SizedBox(width: 430, child: Center(child: _authPanel())),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _brandPanel(compact: true),
                        _authPanel(),
                      ],
                    ),
            );
            return SingleChildScrollView(
              padding: EdgeInsets.all(wide ? 26 : 11),
              child: Center(child: content),
            );
          },
        ),
      ),
    );
  }
}
