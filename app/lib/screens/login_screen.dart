import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../state/app_state.dart';
import '../theme/brand.dart';
import '../widgets/common.dart';
import 'set_password_screen.dart';

enum _Mode { signIn, setUp, register }

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _next = TextEditingController();
  final _form = GlobalKey<FormState>();
  _Mode _mode = _Mode.signIn;
  bool _busy = false;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final state = AppScope.read(context);
    setState(() => _busy = true);
    try {
      switch (_mode) {
        case _Mode.signIn:
          await state.login(_email.text, _password.text);
        case _Mode.setUp:
          await state.activateInvitedLogin(
            _email.text,
            _password.text,
            _next.text,
          );
        case _Mode.register:
          await state.register(_email.text, _password.text);
          if (!mounted) return;
          showInfo(
            context,
            'Account created. Verify your email, then sign in to accept your invitation.',
          );
          _setMode(_Mode.signIn);
      }
    } catch (e) {
      if (mounted) showError(context, _error(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setMode(_Mode m) {
    _form.currentState?.reset();
    _password.clear();
    _next.clear();
    setState(() => _mode = m);
  }

  static const _askManager =
      'Ask your manager for a temporary password, then choose "Invited? Set up your account".';

  Object _error(Object e) {
    if (e is! HttpException) return e;
    return switch ((_mode, e.status)) {
      (_Mode.setUp, 401) => 'The email and temporary password don\'t match. Check both with your manager.',
      (_Mode.signIn, 401) => 'Wrong email or password. If you signed up yourself, verify your email first.',
      (_Mode.register, 424) =>
        'Sign-up needs a verification email, but this server can\'t send email yet. $_askManager',
      (_Mode.register, 409) =>
        'A sign-up for this email is already waiting for verification. Check your inbox. $_askManager',
      (_Mode.register, 403) =>
        'Self sign-up is turned off on this server. $_askManager',
      _ => e,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.surfaceContainerLow,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              color: Brand.cream,
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Image.asset(
                        Brand.logo,
                        height: 180,
                        semanticLabel: 'Generative AI Fast Media logo',
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Ad Agency Studio',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        switch (_mode) {
                          _Mode.signIn => 'Sign in to your agency workspace',
                          _Mode.setUp =>
                            'Enter your invitation email, the temporary password from your manager '
                                'and a new password of your own',
                          _Mode.register => 'Sign up with your invitation email; you\'ll verify it by email',
                        },
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 24),
                      TextFormField(
                        controller: _email,
                        decoration: const InputDecoration(
                          labelText: 'Email',
                          border: OutlineInputBorder(),
                        ),
                        keyboardType: TextInputType.emailAddress,
                        validator: (v) => v != null && v.contains('@')
                            ? null
                            : 'Enter a valid email',
                      ),
                      const SizedBox(height: 16),
                      if (_mode == _Mode.setUp)
                        ...passwordChangeFields(
                          current: _password,
                          next: _next,
                          currentLabel: 'Temporary password from your manager',
                          onSubmit: _submit,
                        )
                      else
                        TextFormField(
                          controller: _password,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Password',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) => v != null && v.length >= 8
                              ? null
                              : 'At least 8 characters',
                          onFieldSubmitted: (_) => _submit(),
                        ),
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(switch (_mode) {
                            _Mode.signIn => 'Sign in',
                            _Mode.setUp => 'Set password and sign in',
                            _Mode.register => 'Create account',
                          }),
                        ),
                      ),
                      if (_mode != _Mode.signIn)
                        TextButton(
                          onPressed: () => _setMode(_Mode.signIn),
                          child: const Text('Already have an account? Sign in'),
                        ),
                      if (_mode != _Mode.setUp)
                        TextButton(
                          onPressed: () => _setMode(_Mode.setUp),
                          child: const Text('Invited? Set up your account'),
                        ),
                      if (_mode == _Mode.setUp)
                        TextButton(
                          onPressed: () => _setMode(_Mode.register),
                          child: const Text(
                            'No temporary password? Sign up with email verification',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
