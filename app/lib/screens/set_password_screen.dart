import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../theme/brand.dart';
import '../widgets/common.dart';

/// Shown after signing in with a manager-set temporary password: the user must choose their own
/// before they can join an agency.
class SetPasswordScreen extends StatefulWidget {
  const SetPasswordScreen({super.key});

  @override
  State<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends State<SetPasswordScreen> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _busy = false;

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    await guard(
      context,
      () => AppScope.read(context).changePassword(_current.text, _next.text),
      success: 'Password changed',
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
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
                      Text(
                        'Choose your own password',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${s.email} has a temporary password from your manager. '
                        'Replace it to accept your invitation.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      ...passwordChangeFields(
                        current: _current,
                        next: _next,
                        currentLabel: 'Temporary password',
                        onSubmit: _submit,
                      ),
                      const SizedBox(height: 24),
                      FilledButton(
                        onPressed: _busy ? null : _submit,
                        child: const Padding(
                          padding: EdgeInsets.all(12),
                          child: Text('Set password'),
                        ),
                      ),
                      TextButton(
                        onPressed: s.logout,
                        child: const Text('Sign out'),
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

/// Current password, new password and repeat fields, 16 px apart, with validation.
List<Widget> passwordChangeFields({
  required TextEditingController current,
  required TextEditingController next,
  required String currentLabel,
  VoidCallback? onSubmit,
}) => [
  TextFormField(
    controller: current,
    obscureText: true,
    decoration: InputDecoration(
      labelText: currentLabel,
      border: const OutlineInputBorder(),
    ),
    validator: (v) => (v ?? '').isEmpty ? 'Required' : null,
  ),
  const SizedBox(height: 16),
  TextFormField(
    controller: next,
    obscureText: true,
    decoration: const InputDecoration(
      labelText: 'New password (min 8 chars)',
      border: OutlineInputBorder(),
    ),
    validator: (v) {
      if ((v ?? '').length < 8) return 'Use at least 8 characters';
      if (v == current.text) return 'Choose a different password';
      return null;
    },
  ),
  const SizedBox(height: 16),
  TextFormField(
    obscureText: true,
    decoration: const InputDecoration(
      labelText: 'Repeat new password',
      border: OutlineInputBorder(),
    ),
    validator: (v) => v != next.text ? 'Passwords don\'t match' : null,
    onFieldSubmitted: (_) => onSubmit?.call(),
  ),
];
