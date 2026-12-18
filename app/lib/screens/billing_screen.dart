import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';

class BillingScreen extends StatefulWidget {
  const BillingScreen({super.key});

  @override
  State<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends State<BillingScreen> {
  late Future<List<Rec>> _payments = _loadPayments();
  late Future<Map<String, dynamic>> _credits = _loadCredits();

  Future<List<Rec>> _loadPayments() {
    final s = AppScope.read(context);
    return s.listAll(
      'payments',
      filters: s.agencyFilter(),
      order: ['-created'],
    );
  }

  Future<Map<String, dynamic>> _loadCredits() async {
    final or = AppScope.read(context).openRouter;
    if (or == null) return {};
    final key = await or.keyInfo();
    final credits = await or.credits();
    return {
      'key': key,
      if (credits != null) 'total': credits.total,
      if (credits != null) 'used': credits.used,
    };
  }

  Future<void> _payMonthly() async {
    final s = AppScope.read(context);
    final a = s.agency!;
    final link = a['payment_link'] as String?;
    if (link == null || link.isEmpty) {
      showError(
        context,
        'Card payments are not configured for this agency yet. Contact the service admin.',
      );
      return;
    }
    final period = DateFormat('yyyy-MM').format(DateTime.now());
    final uri = Uri.parse(link).replace(
      queryParameters: {
        ...Uri.parse(link).queryParameters,
        'prefilled_email': s.email,
        'client_reference_id': 'agency-${a['id']}-$period',
      },
    );
    final ok = await guard(context, () async {
      await s.api('payments').create({
        'agency_id': a['id'],
        'amount': a['monthly_fee'],
        'period': period,
        'status': 'pending',
        'reference': 'agency-${a['id']}-$period',
        'created_by': s.userId,
      });
      await launchUrl(uri, webOnlyWindowName: '_blank');
    });
    if (ok) setState(() => _payments = _loadPayments());
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final a = s.agency!;
    final theme = Theme.of(context);
    final paidUp =
        a['subscription_status'] == 'active' &&
        ((a['paid_until'] as num?) ?? 0) * 1000 >
            DateTime.now().millisecondsSinceEpoch;
    return PageScaffold(
      title: 'Billing & credits',
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Service subscription',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(width: 12),
                      StatusChip('${a['subscription_status']}'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Monthly fee: ${money(a['monthly_fee'])}'),
                  Text('Paid until: ${fmtDate(a['paid_until'])}'),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    // A recurring Stripe link renews by itself; paying again would add a second subscription.
                    onPressed: paidUp ? null : _payMonthly,
                    icon: const Icon(Icons.credit_card),
                    label: Text('Pay ${money(a['monthly_fee'])} by card'),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    paidUp
                        ? 'Paid up. Stripe renews the subscription automatically each month.'
                        : 'Opens the secure Stripe checkout. The subscription becomes active automatically once Stripe confirms the payment.',
                    style: theme.textTheme.bodySmall,
                  ),
                  const Divider(height: 32),
                  Text('Payment history', style: theme.textTheme.titleSmall),
                  FutureView<List<Rec>>(
                    future: _payments,
                    builder: (context, rows) => rows.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(8),
                            child: Text('No payments yet.'),
                          )
                        : Column(
                            children: [
                              for (final p in rows)
                                ListTile(
                                  dense: true,
                                  title: Text(
                                    '${p['period']} · ${money(p['amount'])}',
                                  ),
                                  subtitle: Text(fmtDateTime(p['created'])),
                                  trailing: StatusChip('${p['status']}'),
                                ),
                            ],
                          ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'OpenRouter credits',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  if (s.openRouter == null)
                    const Text(
                      'Add an OpenRouter API key in Settings to see usage.',
                    )
                  else
                    FutureView<Map<String, dynamic>>(
                      future: _credits,
                      onRetry: () => setState(() => _credits = _loadCredits()),
                      builder: (context, c) {
                        final key = c['key'] as Map? ?? {};
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (c['total'] != null) ...[
                              Text(
                                'Account balance: ${money((c['total'] as double) - (c['used'] as double))}',
                              ),
                              Text(
                                'Purchased ${money(c['total'])} · used ${money(c['used'])}',
                              ),
                            ],
                            Text(
                              'This key has spent ${money(key['usage'] ?? 0)}'
                              '${key['limit'] != null ? ' of its ${money(key['limit'])} limit (${money(key['limit_remaining'] ?? 0)} left)' : ''}',
                            ),
                          ],
                        );
                      },
                    ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: () => launchUrl(
                      Uri.parse(openRouterCreditsPage),
                      webOnlyWindowName: '_blank',
                    ),
                    icon: const Icon(Icons.add_card),
                    label: const Text('Buy more OpenRouter credits'),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'OpenRouter sells credits through its own checkout; credits apply to the account that owns this agency\'s API key.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
