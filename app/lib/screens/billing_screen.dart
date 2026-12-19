import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../state/app_state.dart';
import '../widgets/common.dart';

class BillingScreen extends StatefulWidget {
  const BillingScreen({super.key});

  @override
  State<BillingScreen> createState() => _BillingScreenState();
}

String _money(Object? v) => v == null ? '–' : money(v as num);

class _BillingScreenState extends State<BillingScreen> {
  late Future<List<Rec>> _payments = _loadPayments();
  late Future<List<Rec>> _keys = _loadKeys();
  bool _busy = false;

  Future<List<Rec>> _loadPayments() {
    final s = AppScope.read(context);
    return s.listAll(
      'payments',
      filters: s.agencyFilter(),
      order: ['-created'],
    );
  }

  /// Each customer's OpenRouter key spend, as last read from OpenRouter by the server.
  Future<List<Rec>> _loadKeys() {
    final s = AppScope.read(context);
    return s.listAll(
      'customers_view',
      filters: s.agencyFilter(),
      order: ['name'],
    );
  }

  /// Calls a Stripe handler in TrailBase; the Stripe secret never reaches the app.
  Future<Map<String, dynamic>> _stripe(
    String action, [
    Map<String, dynamic> extra = const {},
  ]) async {
    final s = AppScope.read(context);
    final resp = await s.client.fetch(
      '/api/agency/stripe/$action',
      method: Method.post,
      body: jsonEncode({
        'agency_id': s.agencyId,
        // The web app returns to itself; desktop returns to the deployment's public URL.
        if (kIsWeb)
          'return_url': Uri.base.replace(query: '', fragment: '').toString(),
        ...extra,
      }),
    );
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  Future<void> _open(String action, String success) async {
    setState(() => _busy = true);
    await guard(context, () async {
      final url = (await _stripe(action))['url'] as String;
      await launchUrl(Uri.parse(url), webOnlyWindowName: '_blank');
    }, success: success);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _setCancel(bool cancel) async {
    final a = AppScope.read(context).agency!;
    if (cancel &&
        !await confirm(
          context,
          'Cancel the subscription? The agency keeps full access until ${fmtDate(a['paid_until'])} '
          'and is not charged again. You can resume before then.',
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    final ok = await guard(
      context,
      () => _stripe('cancel', {'resume': !cancel}),
      success: cancel
          ? 'Subscription cancelled at the end of the paid period'
          : 'Subscription resumed',
    );
    if (ok && mounted) await AppScope.read(context).refresh();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _reload() async {
    await AppScope.read(context).refresh();
    if (mounted) {
      setState(() {
        _payments = _loadPayments();
        _keys = _loadKeys();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final a = s.agency!;
    final theme = Theme.of(context);
    final status = '${a['subscription_status']}';
    final hasSub =
        (a['stripe_subscription_id'] ?? '') != '' && status != 'cancelled';
    final cancelling = hasSub && a['cancel_at_period_end'] == 1;
    final hasCustomer = (a['stripe_customer_id'] ?? '') != '';
    return PageScaffold(
      title: 'Billing & credits',
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Service subscription',
                        style: theme.textTheme.titleMedium,
                      ),
                      StatusChip(cancelling ? 'cancelling' : status),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Monthly fee: ${money(a['monthly_fee'])}'),
                  Text(
                    cancelling
                        ? 'Access ends: ${fmtDate(a['paid_until'])}'
                        : hasSub
                        ? 'Renews: ${fmtDate(a['paid_until'])}'
                        : 'Paid until: ${fmtDate(a['paid_until'])}',
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (!hasSub)
                        FilledButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _open(
                                  'checkout',
                                  'Finish paying on the Stripe page. The subscription activates once Stripe confirms it.',
                                ),
                          icon: const Icon(Icons.credit_card),
                          label: Text(
                            'Subscribe for ${money(a['monthly_fee'])}/month',
                          ),
                        ),
                      if (hasSub && !cancelling)
                        OutlinedButton.icon(
                          onPressed: _busy ? null : () => _setCancel(true),
                          icon: const Icon(Icons.cancel_outlined),
                          label: const Text('Cancel subscription'),
                        ),
                      if (cancelling)
                        FilledButton.icon(
                          onPressed: _busy ? null : () => _setCancel(false),
                          icon: const Icon(Icons.replay),
                          label: const Text('Resume subscription'),
                        ),
                      if (hasCustomer)
                        TextButton.icon(
                          onPressed: _busy
                              ? null
                              : () => _open(
                                  'portal',
                                  'Stripe billing opened in a new tab',
                                ),
                          icon: const Icon(Icons.receipt_long),
                          label: const Text('Manage billing & invoices'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    hasSub
                        ? 'Cancel anytime: access continues until the end of the paid month and no further charges are made. '
                              'Manage billing opens Stripe to change the card or download invoices.'
                        : 'Opens the secure Stripe checkout. Card details stay with Stripe. Cancel anytime.',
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
                    'OpenRouter keys by customer',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  FutureView<List<Rec>>(
                    future: _keys,
                    onRetry: () => setState(() => _keys = _loadKeys()),
                    builder: (context, rows) => rows.isEmpty
                        ? const Text('No customers yet.')
                        : SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: DataTable(
                              columns: const [
                                DataColumn(label: Text('Customer')),
                                DataColumn(label: Text('Key')),
                                DataColumn(
                                  label: Text('This month (UTC)'),
                                  numeric: true,
                                ),
                                DataColumn(
                                  label: Text('All time'),
                                  numeric: true,
                                ),
                                DataColumn(
                                  label: Text('Limit left'),
                                  numeric: true,
                                ),
                                DataColumn(label: Text('Checked')),
                              ],
                              rows: [
                                for (final c in rows)
                                  DataRow(
                                    cells: [
                                      DataCell(Text('${c['name']}')),
                                      DataCell(
                                        Text(
                                          '${c['openrouter_key_hint'] ?? ''}'
                                                  .isEmpty
                                              ? 'not set'
                                              : '${c['openrouter_key_hint']}',
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          _money(c['openrouter_usage_month']),
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          _money(c['openrouter_usage_total']),
                                        ),
                                      ),
                                      DataCell(
                                        Text(
                                          c['openrouter_limit'] == null
                                              ? 'no limit'
                                              : _money(
                                                  c['openrouter_limit_remaining'],
                                                ),
                                        ),
                                      ),
                                      DataCell(
                                        Tooltip(
                                          message:
                                              '${c['openrouter_check_error'] ?? ''}',
                                          child: Text(
                                            c['openrouter_check_error'] != null
                                                ? 'error'
                                                : c['openrouter_checked_at'] ==
                                                      null
                                                ? '–'
                                                : fmtDateTime(
                                                    c['openrouter_checked_at'],
                                                  ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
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
                    'Each customer buys credits on the OpenRouter account that owns its key. Figures come from OpenRouter and refresh every few minutes.',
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
