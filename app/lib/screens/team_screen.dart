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
    final ok = await guard(context, () async {
      await s.api('invites').create({
        'agency_id': s.agencyId,
        'email': _email.text.trim(),
        'role': 'artist',
        'invited_by': s.userId,
      });
    }, success: 'Artist invited');
    if (ok) {
      _email.clear();
      _reload();
    }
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
                        'The artist signs in (or creates an account) with this email and accepts the invitation.',
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _email,
                              decoration: const InputDecoration(
                                labelText: 'Artist email',
                                border: OutlineInputBorder(),
                              ),
                              onSubmitted: (_) => _invite(),
                            ),
                          ),
                          const SizedBox(width: 12),
                          FilledButton.icon(
                            onPressed: _invite,
                            icon: const Icon(Icons.person_add_alt),
                            label: const Text('Invite artist'),
                          ),
                        ],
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
                      ? IconButton(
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
