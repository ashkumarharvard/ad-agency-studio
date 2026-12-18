import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import '../state/app_state.dart';
import '../widgets/common.dart';

class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key});

  @override
  State<AdminScreen> createState() => _AdminScreenState();
}

class _AdminData {
  final List<Rec> agencies, members, invites, payments;
  _AdminData(this.agencies, this.members, this.invites, this.payments);
}

class _AdminScreenState extends State<AdminScreen> {
  late Future<_AdminData> _f = _load();

  Future<_AdminData> _load() async {
    final s = AppScope.read(context);
    final r = await Future.wait([
      s.listAll('agencies', order: ['name']),
      s.listAll('members'),
      s.listAll('invites'),
      s.listAll('payments', order: ['-created']),
    ]);
    return _AdminData(r[0], r[1], r[2], r[3]);
  }

  void _reload() {
    setState(() => _f = _load());
    AppScope.read(context).refresh();
  }

  Future<void> _editAgency([Rec? agency]) async {
    final s = AppScope.read(context);
    final name = TextEditingController(text: agency?['name'] ?? '');
    final fee = TextEditingController(
      text: '${agency?['monthly_fee'] ?? 99.0}',
    );
    final link = TextEditingController(text: agency?['payment_link'] ?? '');
    final contactName = TextEditingController(
      text: agency?['contact_name'] ?? '',
    );
    final contactEmail = TextEditingController(
      text: agency?['contact_email'] ?? '',
    );
    final contactPhone = TextEditingController(
      text: agency?['contact_phone'] ?? '',
    );
    var status = '${agency?['subscription_status'] ?? 'trial'}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(agency == null ? 'Create agency' : 'Edit agency'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: name,
                    decoration: const InputDecoration(labelText: 'Agency name'),
                  ),
                  TextField(
                    controller: contactName,
                    decoration: const InputDecoration(
                      labelText: 'Contact name (optional)',
                    ),
                  ),
                  TextField(
                    controller: contactEmail,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Contact email (optional)',
                    ),
                  ),
                  TextField(
                    controller: contactPhone,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(
                      labelText: 'Contact phone (optional)',
                    ),
                  ),
                  TextField(
                    controller: fee,
                    decoration: const InputDecoration(
                      labelText: 'Monthly fee (USD)',
                    ),
                  ),
                  TextField(
                    controller: link,
                    decoration: const InputDecoration(
                      labelText: 'Card payment link (e.g. Stripe Payment Link)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: status,
                    decoration: const InputDecoration(
                      labelText: 'Subscription status',
                    ),
                    items: [
                      for (final v in [
                        'trial',
                        'active',
                        'past_due',
                        'cancelled',
                      ])
                        DropdownMenuItem(value: v, child: Text(v)),
                    ],
                    onChanged: (v) => set(() => status = v!),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final data = {
      'name': name.text.trim(),
      'contact_name': optional(contactName),
      'contact_email': optional(contactEmail),
      'contact_phone': optional(contactPhone),
      'monthly_fee': double.tryParse(fee.text) ?? 99.0,
      'payment_link': link.text.trim().isEmpty ? null : link.text.trim(),
      'subscription_status': status,
    };
    final saved = await guard(context, () async {
      if (agency == null) {
        await s.api('agencies').create(data);
      } else {
        await s.api('agencies').update(RecordId.integer(agency['id']), data);
      }
    }, success: agency == null ? 'Agency created' : 'Agency updated');
    if (saved) _reload();
  }

  Future<void> _enrollManager(Rec agency) async {
    final s = AppScope.read(context);
    final email = TextEditingController();
    final password = TextEditingController();
    var createAccount = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text('Enroll manager for ${agency['name']}'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: email,
                  decoration: const InputDecoration(labelText: 'Manager email'),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: createAccount,
                  onChanged: (v) => set(() => createAccount = v!),
                  title: const Text('Create login with temporary password'),
                ),
                if (createAccount)
                  TextField(
                    controller: password,
                    decoration: const InputDecoration(
                      labelText: 'Temporary password (min 8 chars)',
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Enroll'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final done = await guard(
      context,
      () async {
        if (createAccount) {
          await s.adminCreateUser(email.text, password.text);
        }
        await s.api('invites').create({
          'agency_id': agency['id'],
          'email': email.text.trim(),
          'role': 'manager',
          'invited_by': s.userId,
        });
      },
      success: 'Manager invited. They accept the invitation after signing in.',
    );
    if (done) _reload();
  }

  Future<void> _markPaid(Rec payment, Rec agency) async {
    final s = AppScope.read(context);
    final now = DateTime.now();
    final paidUntil =
        agency['paid_until'] is int &&
            fromEpoch(agency['paid_until']).isAfter(now)
        ? fromEpoch(agency['paid_until'])
        : now;
    final done = await guard(context, () async {
      await s.api('payments').update(RecordId.integer(payment['id']), {
        'status': 'paid',
      });
      await s.api('agencies').update(RecordId.integer(agency['id']), {
        'subscription_status': 'active',
        'paid_until': toEpoch(paidUntil.add(const Duration(days: 30))),
      });
    }, success: 'Payment confirmed; subscription active');
    if (done) _reload();
  }

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Agencies',
      actions: [
        FilledButton.icon(
          onPressed: () => _editAgency(),
          icon: const Icon(Icons.add),
          label: const Text('Create agency'),
        ),
      ],
      child: FutureView<_AdminData>(
        future: _f,
        onRetry: _reload,
        builder: (context, d) {
          if (d.agencies.isEmpty) {
            return const Center(child: Text('No agencies yet.'));
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final a in d.agencies)
                Card(
                  child: ExpansionTile(
                    leading: const Icon(Icons.business),
                    title: Text(a['name']),
                    subtitle: Wrap(
                      spacing: 8,
                      children: [
                        StatusChip('${a['subscription_status']}'),
                        Text('${money(a['monthly_fee'])}/month'),
                        Text('Paid until ${fmtDate(a['paid_until'])}'),
                      ],
                    ),
                    trailing: Wrap(
                      children: [
                        IconButton(
                          tooltip: 'Edit agency',
                          onPressed: () => _editAgency(a),
                          icon: const Icon(Icons.edit_outlined),
                        ),
                        TextButton.icon(
                          onPressed: () => _enrollManager(a),
                          icon: const Icon(Icons.person_add_alt),
                          label: const Text('Enroll manager'),
                        ),
                      ],
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    expandedCrossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Contact: ${contactLine(a)}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Members',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      for (final m in d.members.where(
                        (m) => m['agency_id'] == a['id'],
                      ))
                        Text('${m['email']} (${m['role']})'),
                      for (final i in d.invites.where(
                        (i) => i['agency_id'] == a['id'] && i['accepted'] == 0,
                      ))
                        Text(
                          '${i['email']} (${i['role']}, invitation pending)',
                        ),
                      const SizedBox(height: 12),
                      const Text(
                        'Payments',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      for (final p in d.payments.where(
                        (p) => p['agency_id'] == a['id'],
                      ))
                        Row(
                          children: [
                            Text('${p['period']}  ${money(p['amount'])}  '),
                            StatusChip('${p['status']}'),
                            if (p['status'] == 'pending')
                              TextButton(
                                onPressed: () => _markPaid(p, a),
                                child: const Text('Mark paid'),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

String? optional(TextEditingController c) =>
    c.text.trim().isEmpty ? null : c.text.trim();

String contactLine(Rec a) {
  final parts = [
    a['contact_name'],
    a['contact_email'],
    a['contact_phone'],
  ].where((v) => v != null && '$v'.isNotEmpty).join(' · ');
  return parts.isEmpty ? 'not set' : parts;
}
