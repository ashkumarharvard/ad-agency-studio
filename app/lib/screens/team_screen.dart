import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../state/app_state.dart';
import '../widgets/common.dart';

class TeamScreen extends StatefulWidget {
  const TeamScreen({super.key});

  @override
  State<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends State<TeamScreen> {
  late Future<List<List<Rec>>> _f = _load();
  final _email = TextEditingController();
  final _password = TextEditingController();

  Future<List<List<Rec>>> _load() {
    final s = AppScope.read(context);
    return Future.wait([
      s.listAll('members', filters: s.agencyFilter(), order: ['role', 'email']),
      s.listAll('invites', filters: s.agencyFilter(), order: ['-created']),
    ]);
  }

  void _reload() => setState(() => _f = _load());

  Future<void> _invite() async {
    final s = AppScope.read(context);
    final email = _email.text.trim();
    final password = _password.text;
    if (password.isNotEmpty && password.length < 8) {
      showError(
        context,
        'The temporary password must be at least 8 characters.',
      );
      return;
    }
    final ok = await guard(
      context,
      () async {
        await s.api('invites').create({
          'agency_id': s.agencyId,
          'email': email,
          'role': 'artist',
          'invited_by': s.userId,
        });
        if (password.isNotEmpty) {
          await s.createArtistLogin(email, password);
        }
      },
      success: password.isEmpty ? 'Artist invited' : 'Artist invited with a login. Share the email and temporary password with them.',
    );
    if (ok) {
      _email.clear();
      _password.clear();
    }
    _reload();
  }

  Future<void> _setPassword(Rec invite) async {
    final s = AppScope.read(context);
    final password = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Create login'),
        content: DialogForm(
          width: 420,
          children: [
            Text(
              'Creates a login for ${invite['email']} with this temporary password. '
              'Share it with the artist; they can change it after signing in.',
            ),
            TextField(
              controller: password,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Temporary password (min 8 chars)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Create login'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await guard(
      context,
      () => s.createArtistLogin('${invite['email']}', password.text),
      success: 'Login created. Share the email and temporary password with the artist.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return PageScaffold(
      title: 'Team',
      child: FutureView<List<List<Rec>>>(
        future: _f,
        onRetry: _reload,
        builder: (context, d) {
          final members = d[0];
          final invites = d[1].where((i) => i['accepted'] == 0).toList();
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Enroll an artist',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Set a temporary password and share it with the artist. They choose '
                        '"Invited? Set up your account", enter this email, the temporary password and a '
                        'new password of their own, then accept the invitation. Leave it blank if the '
                        'artist already has an account or your server sends verification emails.',
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _email,
                        decoration: const InputDecoration(
                          labelText: 'Artist email',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _password,
                        decoration: const InputDecoration(
                          labelText:
                              'Temporary password (optional, min 8 chars)',
                          border: OutlineInputBorder(),
                        ),
                        onSubmitted: (_) => _invite(),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _invite,
                        icon: const Icon(Icons.person_add_alt),
                        label: const Text('Invite artist'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Members (${members.length})',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final m in members)
                ListTile(
                  leading: Icon(
                    m['role'] == 'manager'
                        ? Icons.manage_accounts
                        : Icons.brush_outlined,
                  ),
                  title: Text('${m['email']}'),
                  subtitle: Text(
                    '${m['role']} · joined ${fmtDate(m['created'])}',
                  ),
                  trailing: m['role'] == 'artist'
                      ? IconButton(
                          tooltip: 'Remove artist',
                          icon: const Icon(Icons.person_remove_outlined),
                          onPressed: () async {
                            if (!await confirm(
                              context,
                              'Remove ${m['email']} from the agency?',
                            )) {
                              return;
                            }
                            if (!context.mounted) return;
                            if (await guard(
                              context,
                              () => s
                                  .api('members')
                                  .delete(RecordId.integer(m['id'])),
                            )) {
                              _reload();
                            }
                          },
                        )
                      : null,
                ),
              const SizedBox(height: 16),
              Text(
                'Pending invitations (${invites.length})',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              for (final i in invites)
                ListTile(
                  leading: const Icon(Icons.mail_outline),
                  title: Text('${i['email']}'),
                  subtitle: Text('${i['role']} · ${fmtDateTime(i['created'])}'),
                  trailing: i['role'] == 'artist'
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Create login',
                              icon: const Icon(Icons.key_outlined),
                              onPressed: () => _setPassword(i),
                            ),
                            IconButton(
                              tooltip: 'Revoke invitation',
                              icon: const Icon(Icons.close),
                              onPressed: () async {
                                if (await guard(
                                  context,
                                  () => s
                                      .api('invites')
                                      .delete(RecordId.integer(i['id'])),
                                )) {
                                  _reload();
                                }
                              },
                            ),
                          ],
                        )
                      : null,
                ),
            ],
          );
        },
      ),
    );
  }
}
