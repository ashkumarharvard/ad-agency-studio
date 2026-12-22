import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../widgets/common.dart';

class InvitesScreen extends StatelessWidget {
  const InvitesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return PageScaffold(
      title: 'Invitations',
      child: s.pendingInvites.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'You are not part of an agency yet.\n'
                  'Ask an admin or agency manager to invite ${s.email}.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final i in s.pendingInvites)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.mail_outline),
                      title: Text(
                        'Join ${s.inviteAgencyNames[i['agency_id']] ?? 'agency #${i['agency_id']}'} as ${i['role']}',
                      ),
                      subtitle: Text('Invited ${fmtDateTime(i['created'])}'),
                      trailing: FilledButton(
                        onPressed: () => guard(
                          context,
                          () => s.acceptInvite(i),
                          success: 'Invitation accepted',
                        ),
                        child: const Text('Accept'),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
