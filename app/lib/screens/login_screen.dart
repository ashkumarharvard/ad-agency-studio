import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../state/app_state.dart';
import '../theme/brand.dart';
import '../widgets/common.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _register = false;
  bool _busy = false;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final state = AppScope.read(context);
    setState(() => _busy = true);
    try {
      if (_register) {
        await state.register(_email.text, _password.text);
        if (!mounted) return;
        showInfo(
          context,
          'Account created. Verify your email, then sign in to accept your invitation.',
        );
        setState(() => _register = false);
      } else {
        await state.login(_email.text, _password.text);
      }
    } catch (e) {
      if (mounted) {
        showError(context, _register ? _registerError(e) : _loginError(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static const _askManager =
      'Ask your manager to create your login from the Team page.';

  Object _registerError(Object e) {
    if (e is! HttpException) return e;
    return switch (e.status) {
      424 =>
        'Sign-up needs a verification email, but this server can\'t send email yet. $_askManager',
      409 =>
        'A sign-up for this email is already waiting for verification. Check your inbox, '
            'or $_askManager',
      403 => 'Self sign-up is turned off on this server. $_askManager',
      _ => e,
    };
  }

  Object _loginError(Object e) {
    if (e is HttpException && e.status == 401) {
      return 'Wrong email or password. If you just created an account, verify your email first, '
          'or $_askManager';
    }
    return e;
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
                        _register
                            ? 'Create an account for your invitation email'
                            : 'Sign in to your agency workspace',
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
                          child: Text(_register ? 'Create account' : 'Sign in'),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() => _register = !_register),
                        child: Text(
                          _register
                              ? 'Already have an account? Sign in'
                              : 'Invited? Create an account',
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
