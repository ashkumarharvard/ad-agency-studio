import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../services/blob.dart';
import '../services/creative.dart';
import '../state/app_state.dart';
import '../widgets/adaptive.dart';
import '../widgets/common.dart';
import '../widgets/media_view.dart';
import 'usage_screen.dart' show billingState, costOf, usageCsv;

/// Read-only platform view for the admin: every agency, its customers, their content,
/// posts, costs and the agency's subscription billing.
class AdminOverviewScreen extends StatefulWidget {
  const AdminOverviewScreen({super.key});

  @override
  State<AdminOverviewScreen> createState() => _AdminOverviewScreenState();
}

int _monthStart([int back = 0]) {
  final now = DateTime.now().toUtc();
  return toEpoch(DateTime.utc(now.year, now.month - back));
}

class _Data {
  final List<Rec> agencies, customers, contacts, contents, usage, payments;
  final List<Rec> members, campaigns, schedules, accounts;
  _Data(
    this.agencies,
    this.customers,
    this.contacts,
    this.contents,
    this.usage,
    this.payments,
    this.members,
    this.campaigns,
    this.schedules,
    this.accounts,
  );

  late final agencyNames = {
    for (final a in agencies) a['id'] as int: '${a['name']}',
  };
  late final customerNames = {
    for (final c in customers) c['id'] as int: '${c['name']}',
  };
  late final campaignNames = {
    for (final c in campaigns) c['id'] as int: '${c['name']}',
  };

  /// Customers of an agency, plus a "No customer" entry (id -1) when the agency
  /// has content or usage without a customer, e.g. after a customer was deleted.
  List<Rec> customersFor(int agency) => [
    ...customersOf(agency),
    if ([
      ...contents,
      ...usage,
    ].any((r) => r['agency_id'] == agency && r['customer_id'] == null))
      {'id': -1, 'agency_id': agency, 'name': 'No customer'},
  ];

  bool _of(Rec row, Rec customer) =>
      row['agency_id'] == customer['agency_id'] &&
      row['customer_id'] == (customer['id'] == -1 ? null : customer['id']);
  List<Rec> contentsFor(Rec customer) =>
      contents.where((r) => _of(r, customer)).toList();
  List<Rec> usageFor(Rec customer) =>
      usage.where((r) => _of(r, customer)).toList();

  List<Rec> customersOf(int agency) =>
      customers.where((c) => c['agency_id'] == agency).toList();
  List<Rec> contentsOf({int? agency, int? customer}) => contents
      .where(
        (c) =>
            (agency == null || c['agency_id'] == agency) &&
            (customer == null || c['customer_id'] == customer),
      )
      .toList();
  List<Rec> usageOf({int? agency, int? customer}) => usage
      .where(
        (u) =>
            (agency == null || u['agency_id'] == agency) &&
            (customer == null || u['customer_id'] == customer),
      )
      .toList();
  Rec? contactOf(int customer) =>
      contacts.where((c) => c['id'] == customer).firstOrNull;

  /// Posts go to a customer's own social accounts.
  List<Rec> postsOf(int customer) {
    final ids = {
      for (final a in accounts)
        if (a['customer_id'] == customer) a['id'],
    };
    return schedules
        .where((s) => ids.contains(s['social_account_id']))
        .toList();
  }

  /// What OpenRouter billed this month on the customers' own keys,
  /// including any use of those keys outside this app.
  /// Customers sharing one key report the same snapshot, so each key counts once.
  double keyBill({int? agency}) {
    final keys = <String, num>{
      for (final c in customers)
        if ((agency == null || c['agency_id'] == agency) &&
            c['openrouter_usage_month'] != null)
          '${c['openrouter_key_hint']}|${c['openrouter_usage_month']}':
              c['openrouter_usage_month'],
    };
    return keys.values.fold(0.0, (t, v) => t + v);
  }

  Rec? accountOf(Object? id) =>
      accounts.where((a) => a['id'] == id).firstOrNull;
}

double _sum(Iterable<Rec> usage, {int? since, int? until}) => usage
    .where(
      (u) =>
          (since == null || (u['created'] as int) >= since) &&
          (until == null || (u['created'] as int) < until),
    )
    .fold(0.0, (t, u) => t + costOf(u));

class _AdminOverviewScreenState extends State<AdminOverviewScreen> {
  late Future<_Data> _f = _load();
  int? _agencyId;
  int? _customerId;

  @override
  void initState() {
    super.initState();
    _agencyId = AppScope.read(context).agencyId;
  }

  Future<_Data> _load() async {
    final s = AppScope.read(context);
    final r = await Future.wait([
      s.listAll('agencies', order: ['name']),
      s.listAll('customers_view', order: ['name']),
      s.listAll('customer_contacts_view'),
      s.listAll('contents', order: ['-created']),
      s.listAll('usage_records', order: ['-created']),
      s.listAll('payments', order: ['-created']),
      s.listAll('members'),
      s.listAll('campaigns', order: ['name']),
      s.listAll('schedules', order: ['-scheduled_at']),
      s.listAll('social_accounts_view'),
    ]);
    return _Data(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9]);
  }

  void _reload() => setState(() => _f = _load());

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Platform overview',
      actions: [
        IconButton(
          tooltip: 'Reload',
          onPressed: _reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
      child: FutureView<_Data>(
        future: _f,
        onRetry: _reload,
        builder: (context, d) => LayoutBuilder(
          builder: (context, box) => _layout(context, d, box.maxWidth),
        ),
      ),
    );
  }

  Widget _layout(BuildContext context, _Data d, double width) {
    final size = WindowSize.of(context);
    // Panes are sized from the space left beside the navigation, not the window.
    final twoPane = width >= 700;
    final threePane = width >= 1180;
    final agency = d.agencies.where((a) => a['id'] == _agencyId).firstOrNull;
    final customer = agency == null
        ? null
        : d
              .customersFor(agency['id'])
              .where((c) => c['id'] == _customerId)
              .firstOrNull;

    void openCustomer(BuildContext ctx, Rec c) {
      if (threePane) {
        setState(() => _customerId = c['id']);
      } else {
        showDetailPage(
          ctx,
          title: '${c['name']}',
          body: (_) => _CustomerPane(data: d, customer: c),
        );
      }
    }

    void openAgency(Rec a) {
      if (twoPane) {
        setState(() {
          _agencyId = a['id'];
          _customerId = null;
        });
      } else {
        showDetailPage(
          context,
          title: '${a['name']}',
          body: (ctx) => _AgencyPane(
            data: d,
            agency: a,
            onCustomer: (c) => openCustomer(ctx, c),
          ),
        );
      }
    }

    final platform = _PlatformPane(
      data: d,
      selected: twoPane ? _agencyId : null,
      onAgency: openAgency,
    );
    if (!twoPane) return platform;

    final cs = Theme.of(context).colorScheme;
    Widget pane(Widget child) => Padding(
      padding: EdgeInsets.fromLTRB(0, 8, size.margin, size.margin),
      child: Material(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
    Widget hint(String t) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          t,
          textAlign: TextAlign.center,
          style: TextStyle(color: cs.onSurfaceVariant),
        ),
      ),
    );
    final agencyPane = agency == null
        ? hint('Select an agency to see its customers, billing and team')
        : _AgencyPane(
            key: ValueKey('agency-${agency['id']}'),
            data: d,
            agency: agency,
            selected: threePane ? _customerId : null,
            onCustomer: (c) => openCustomer(context, c),
          );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 360, child: platform),
        if (threePane) ...[
          SizedBox(width: 360, child: pane(agencyPane)),
          Expanded(
            child: pane(
              customer == null
                  ? hint(
                      'Select a customer to see its content, costs, campaigns and posts',
                    )
                  : _CustomerPane(
                      key: ValueKey('customer-${customer['id']}'),
                      data: d,
                      customer: customer,
                    ),
            ),
          ),
        ] else
          Expanded(child: pane(agencyPane)),
      ],
    );
  }
}

/// Platform totals, agencies ranked by this month's spend, and the latest content.
class _PlatformPane extends StatelessWidget {
  final _Data data;
  final int? selected;
  final ValueChanged<Rec> onAgency;
  const _PlatformPane({
    required this.data,
    required this.selected,
    required this.onAgency,
  });

  @override
  Widget build(BuildContext context) {
    final d = data;
    final theme = Theme.of(context);
    final margin = WindowSize.of(context).margin;
    final month = _monthStart();
    final byStatus = <String, int>{};
    for (final a in d.agencies) {
      byStatus.update(
        '${a['subscription_status']}',
        (v) => v + 1,
        ifAbsent: () => 1,
      );
    }
    final revenue = d.agencies
        .where((a) => a['subscription_status'] == 'active')
        .fold(0.0, (t, a) => t + ((a['monthly_fee'] ?? 0) as num));
    final spend = {
      for (final a in d.agencies)
        a['id'] as int: _sum(d.usageOf(agency: a['id']), since: month),
    };
    final total = spend.values.fold(0.0, (a, b) => a + b);
    final newContent = d.contents.where((c) => (c['created'] as int) >= month);
    final ranked = [...d.agencies]
      ..sort((a, b) => spend[b['id']]!.compareTo(spend[a['id']]!));

    Widget stat(String label, String value, String sub, IconData icon) => Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(icon, color: theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: theme.textTheme.labelMedium),
                  Text(value, style: theme.textTheme.titleLarge),
                  Text(
                    sub,
                    style: theme.textTheme.bodySmall,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    return ListView(
      padding: EdgeInsets.fromLTRB(margin, 8, margin, margin),
      children: [
        GridView.extent(
          maxCrossAxisExtent: 360,
          mainAxisExtent: 112,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          children: [
            stat(
              'Agencies',
              '${d.agencies.length}',
              [for (final e in byStatus.entries) '${e.value} ${e.key}']
                  .join(' · '),
              Icons.apartment,
            ),
            stat(
              'Subscriptions',
              '${money(revenue)}/mo',
              'From ${byStatus['active'] ?? 0} active agencies',
              Icons.credit_card,
            ),
            stat(
              'OpenRouter bill',
              money(d.keyBill()),
              '${money(total)} recorded in app this month',
              Icons.payments_outlined,
            ),
            stat(
              'Content this month',
              '${newContent.length}',
              '${newContent.where((c) => c['source'] == 'uploaded').length} uploaded · '
                  '${d.customers.length} customers',
              Icons.auto_awesome_outlined,
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          'Agencies by recorded spend this month',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (ranked.isEmpty) const Text('No agencies yet.'),
        for (final a in ranked)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            color: a['id'] == selected
                ? theme.colorScheme.secondaryContainer
                : null,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onAgency(a),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${a['name']}',
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        StatusChip('${a['subscription_status']}'),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${d.customersOf(a['id']).length} customers · '
                      '${d.contentsOf(agency: a['id']).length} items · '
                      '${money(spend[a['id']]!)} recorded · '
                      '${money(d.keyBill(agency: a['id']))} OpenRouter bill',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: total == 0 ? 0 : spend[a['id']]! / total,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: 20),
        Text('Latest content', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        if (d.contents.isEmpty) const Text('Nothing created yet.'),
        SizedBox(
          height: d.contents.isEmpty ? 0 : 210,
          // Mouse users can drag the strip as well as use the scrollbar.
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context)
                .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
            child: ListView.separated(
              padding: const EdgeInsets.only(bottom: 12),
              scrollDirection: Axis.horizontal,
              itemCount: d.contents.length.clamp(0, 20),
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final c = d.contents[i];
                return SizedBox(
                  width: 150,
                  child: _ContentTile(
                    content: c,
                    caption:
                        '${d.agencyNames[c['agency_id']] ?? ''}\n'
                        '${d.customerNames[c['customer_id']] ?? 'No customer'}',
                    onTap: () => _showContent(ctx, d, c),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// One agency: its customers, subscription billing and team.
class _AgencyPane extends StatelessWidget {
  final _Data data;
  final Rec agency;
  final int? selected;
  final ValueChanged<Rec> onCustomer;
  const _AgencyPane({
    super.key,
    required this.data,
    required this.agency,
    required this.onCustomer,
    this.selected,
  });

  @override
  Widget build(BuildContext context) {
    final d = data;
    final a = agency;
    final theme = Theme.of(context);
    final month = _monthStart();
    final customers = d.customersFor(a['id']);
    final members = d.members.where((m) => m['agency_id'] == a['id']).toList()
      ..sort((x, y) => '${x['role']}'.compareTo('${y['role']}'));
    final payments = d.payments.where((p) => p['agency_id'] == a['id']);
    final contact = [
      a['contact_name'],
      a['contact_email'],
      a['contact_phone'],
    ].where((v) => '${v ?? ''}'.isNotEmpty).join(' · ');

    Widget kv(String k, String v) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(k, style: theme.textTheme.labelLarge),
          ),
          Expanded(child: SelectableText(v)),
        ],
      ),
    );

    return DefaultTabController(
      length: 3,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text('${a['name']}', style: theme.textTheme.titleMedium),
            subtitle: contact.isEmpty ? null : Text(contact),
            trailing: StatusChip('${a['subscription_status']}'),
          ),
          const TabBar(
            tabs: [
              Tab(text: 'Customers'),
              Tab(text: 'Billing'),
              Tab(text: 'Team'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                customers.isEmpty
                    ? const Center(child: Text('No customers yet.'))
                    : ListView(
                        padding: const EdgeInsets.all(8),
                        children: [
                          for (final c in customers)
                            Card(
                              color: c['id'] == selected
                                  ? theme.colorScheme.secondaryContainer
                                  : null,
                              child: ListTile(
                                leading: const Icon(Icons.storefront_outlined),
                                title: Text('${c['name']}'),
                                subtitle: Text(
                                  '${d.contentsFor(c).length} items · '
                                  '${d.campaigns.where((x) => x['customer_id'] == c['id']).length} campaigns\n'
                                  'App ${money(_sum(d.usageFor(c), since: month))}'
                                  ' · OpenRouter ${c['openrouter_usage_month'] == null ? '–' : money(c['openrouter_usage_month'])}'
                                  ' this month',
                                ),
                                isThreeLine: true,
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () => onCustomer(c),
                              ),
                            ),
                        ],
                      ),
                ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    kv('Subscription', '${a['subscription_status']}'),
                    kv('Monthly fee', money((a['monthly_fee'] ?? 0) as num)),
                    kv(
                      'Paid until',
                      a['paid_until'] == null ? '–' : fmtDate(a['paid_until']),
                    ),
                    if (a['cancel_at_period_end'] == 1)
                      kv('Cancellation', 'Ends at the end of the paid period'),
                    kv(
                      'Stripe',
                      '${a['stripe_subscription_id'] ?? ''}'.isEmpty
                          ? 'No subscription'
                          : 'Subscription on file',
                    ),
                    kv(
                      'OpenRouter bill this month',
                      "${money(d.keyBill(agency: a['id']))} on customers' keys",
                    ),
                    kv(
                      'Recorded in app',
                      money(_sum(d.usageOf(agency: a['id']), since: month)),
                    ),
                    const SizedBox(height: 12),
                    Text('Payments', style: theme.textTheme.titleSmall),
                    if (payments.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('No payments recorded.'),
                      ),
                    for (final p in payments)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${p['period']} · ${money(p['amount'])}'),
                        subtitle: Text(
                          [
                            fmtDate(p['created']),
                            if ('${p['reference'] ?? ''}'.isNotEmpty)
                              '${p['reference']}',
                          ].join(' · '),
                        ),
                        trailing: StatusChip('${p['status']}'),
                      ),
                  ],
                ),
                ListView(
                  padding: const EdgeInsets.all(8),
                  children: [
                    if (members.isEmpty)
                      const ListTile(title: Text('No members yet.')),
                    for (final m in members)
                      ListTile(
                        leading: Icon(
                          m['role'] == 'manager'
                              ? Icons.manage_accounts_outlined
                              : Icons.brush_outlined,
                        ),
                        title: Text('${m['email']}'),
                        subtitle: Text(
                          '${m['role']} · '
                          '${d.contents.where((c) => c['agency_id'] == a['id'] && c['user'] == m['user']).length} items',
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One customer: content, costs, campaigns and posts.
class _CustomerPane extends StatefulWidget {
  final _Data data;
  final Rec customer;
  const _CustomerPane({super.key, required this.data, required this.customer});

  @override
  State<_CustomerPane> createState() => _CustomerPaneState();
}

class _CustomerPaneState extends State<_CustomerPane> {
  String? _kind;

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final c = widget.customer;
    final theme = Theme.of(context);
    final contact = contactSummary(d.contactOf(c['id']));
    return DefaultTabController(
      length: 4,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text('${c['name']}', style: theme.textTheme.titleMedium),
            subtitle: Text(
              [
                d.agencyNames[c['agency_id']] ?? '',
                if (contact.isNotEmpty) contact,
                '${c['openrouter_key_hint'] ?? ''}'.isEmpty
                    ? 'No OpenRouter key'
                    : 'Key ${c['openrouter_key_hint']}',
              ].join(' · '),
            ),
          ),
          const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Content'),
              Tab(text: 'Costs'),
              Tab(text: 'Campaigns'),
              Tab(text: 'Posts'),
            ],
          ),
          Expanded(
            child: TabBarView(
              children: [
                _content(context, d, c),
                _CostsTab(data: d, customer: c),
                _campaigns(context, d, c),
                _posts(context, d, c),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(BuildContext context, _Data d, Rec c) {
    final items = d
        .contentsFor(c)
        .where((x) => _kind == null || x['kind'] == _kind)
        .toList();
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final k in [null, 'text', 'image', 'video'])
                ChoiceChip(
                  label: Text(k ?? 'All'),
                  selected: _kind == k,
                  onSelected: (_) => setState(() => _kind = k),
                ),
            ],
          ),
        ),
        Expanded(
          child: items.isEmpty
              ? const Center(child: Text('No content yet.'))
              : GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 200,
                    mainAxisExtent: 200,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: items.length,
                  itemBuilder: (ctx, i) {
                    final x = items[i];
                    return _ContentTile(
                      content: x,
                      caption:
                          '${x['source'] == 'uploaded' ? 'Uploaded' : 'Generated'} · '
                          '${x['author_email']}',
                      onTap: () => _showContent(ctx, d, x),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _campaigns(BuildContext context, _Data d, Rec c) {
    final list = d.campaigns.where((x) => x['customer_id'] == c['id']).toList();
    if (list.isEmpty) return const Center(child: Text('No campaigns yet.'));
    const brief = {
      'objective': 'Objective',
      'audience': 'Audience',
      'tone': 'Tone',
      'key_message': 'Key message',
      'call_to_action': 'Call to action',
      'avoid': 'Avoid',
    };
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        for (final x in list)
          Card(
            child: ExpansionTile(
              leading: const Icon(Icons.campaign_outlined),
              title: Text('${x['name']}'),
              subtitle: Text(
                '${x['status']} · '
                '${d.contents.where((ct) => ct['campaign_id'] == x['id']).length} items',
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final e in brief.entries)
                  if ('${x[e.key] ?? ''}'.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '${e.value}: ',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            TextSpan(text: '${x[e.key]}'),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _posts(BuildContext context, _Data d, Rec c) {
    final posts = d.postsOf(c['id']);
    if (posts.isEmpty) return const Center(child: Text('No posts scheduled.'));
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        for (final p in posts)
          Card(
            child: ListTile(
              leading: Icon(switch (d.accountOf(
                p['social_account_id'],
              )?['platform']) {
                'facebook' => Icons.facebook,
                'tiktok' => Icons.music_note_outlined,
                _ => Icons.camera_alt_outlined,
              }),
              title: Text(
                '${d.accountOf(p['social_account_id'])?['account_name'] ?? 'Account'}'
                ' · ${fmtDateTime(p['scheduled_at'])}',
              ),
              subtitle: Text(
                '${p['caption']}'.isEmpty
                    ? 'Content #${p['content_id']}'
                    : '${p['caption']}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: StatusChip(
                p['approval'] == 'pending'
                    ? 'awaiting approval'
                    : p['approval'] == 'rejected'
                    ? 'rejected'
                    : '${p['status']}',
              ),
              onTap: () {
                final content = d.contents
                    .where((x) => x['id'] == p['content_id'])
                    .firstOrNull;
                if (content != null) _showContent(context, d, content);
              },
            ),
          ),
      ],
    );
  }
}

/// Costs of one customer: this month against OpenRouter, the last six months,
/// and breakdowns by member and model.
class _CostsTab extends StatelessWidget {
  final _Data data;
  final Rec customer;
  const _CostsTab({required this.data, required this.customer});

  @override
  Widget build(BuildContext context) {
    final d = data;
    final c = customer;
    final theme = Theme.of(context);
    final usage = d.usageFor(c);
    final month = _monthStart();
    final app = _sum(usage, since: month);
    final billed = (c['openrouter_usage_month'] as num?)?.toDouble();
    final months = [
      for (var i = 5; i >= 0; i--)
        (
          label: DateFormat.MMM().format(fromEpoch(_monthStart(i)).toUtc()),
          cost: _sum(
            usage,
            since: _monthStart(i),
            until: i == 0 ? null : _monthStart(i - 1),
          ),
        ),
    ];
    final peak = months.fold(0.0, (m, e) => e.cost > m ? e.cost : m);
    Map<String, (int, double)> by(String key) {
      final out = <String, (int, double)>{};
      for (final u in usage.where((u) => (u['created'] as int) >= month)) {
        final k = '${u[key]}';
        final (n, t) = out[k] ?? (0, 0.0);
        out[k] = (n + 1, t + costOf(u));
      }
      return out;
    }

    Widget breakdown(String title, Map<String, (int, double)> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(title, style: theme.textTheme.titleSmall),
        if (rows.isEmpty) const Text('Nothing this month.'),
        for (final e
            in rows.entries.toList()
              ..sort((a, b) => b.value.$2.compareTo(a.value.$2)))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(child: Text(e.key, overflow: TextOverflow.ellipsis)),
                Text('${e.value.$1}×  '),
                SizedBox(
                  width: 80,
                  child: Text(money(e.value.$2), textAlign: TextAlign.end),
                ),
              ],
            ),
          ),
      ],
    );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            StatCard(
              label: 'App recorded (month)',
              value: money(app),
              icon: Icons.receipt_long_outlined,
            ),
            StatCard(
              label: 'OpenRouter bill (month)',
              value: billed == null ? '–' : money(billed),
              icon: Icons.account_balance_outlined,
            ),
            StatCard(
              label: 'All time',
              value: money(_sum(usage)),
              icon: Icons.functions,
            ),
          ],
        ),
        if (billed != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'Difference ${money(billed - app)}. '
              '${usage.where((u) => billingState(u) == 'verified').length} of '
              '${usage.where((u) => u['status'] == 'succeeded').length} generations verified against OpenRouter.',
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 16),
        Text('Last six months', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        SizedBox(
          height: 120,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final m in months)
                Expanded(
                  child: Tooltip(
                    message: money(m.cost),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Container(
                            height: peak == 0 ? 2 : 2 + 80 * m.cost / peak,
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(m.label, style: theme.textTheme.labelSmall),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        breakdown('By member (this month)', by('user_email')),
        breakdown('By model (this month)', by('model')),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: usage.isEmpty
                ? null
                : () async {
                    final path = await downloadBytes(
                      Uint8List.fromList(
                        utf8.encode(usageCsv(usage, d.customerNames)),
                      ),
                      'usage-${'${c['name']}'.replaceAll(RegExp(r'[^\w-]+'), '_')}.csv',
                      'text/csv',
                    );
                    if (path != null && context.mounted) {
                      showInfo(context, 'Saved to $path');
                    }
                  },
            icon: const Icon(Icons.download),
            label: const Text('Export CSV'),
          ),
        ),
      ],
    );
  }
}

class _ContentTile extends StatelessWidget {
  final Rec content;
  final String caption;
  final VoidCallback onTap;
  const _ContentTile({
    required this.content,
    required this.caption,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: ContentMedia(content: content, thumbnail: true)),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Row(
                children: [
                  Icon(kindIcons[content['kind']], size: 16),
                  const SizedBox(width: 4),
                  // Each caption line (e.g. agency, customer) keeps its own row.
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final line in caption.split('\n'))
                          Text(
                            line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Read-only details of one content item, with its generation cost.
void _showContent(BuildContext context, _Data d, Rec c) {
  final s = AppScope.read(context);
  final usage = d.usage
      .where((u) => u['id'] == c['usage_id'] || u['content_id'] == c['id'])
      .firstOrNull;
  Widget kv(String k, Object? v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(k, style: const TextStyle(fontWeight: FontWeight.bold)),
        SelectableText('${v ?? ''}'),
      ],
    ),
  );
  showDetailPage(
    context,
    title: 'Content #${c['id']}',
    body: (ctx) => Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ContentMedia(content: c),
            const Divider(),
            kv('Agency', d.agencyNames[c['agency_id']]),
            kv('Customer', d.customerNames[c['customer_id']] ?? 'None'),
            kv('Campaign', d.campaignNames[c['campaign_id']] ?? 'None'),
            if (c['source'] == 'uploaded') ...[
              kv('Title', c['prompt']),
              kv('Source', 'Uploaded (not generated)'),
            ] else ...[
              kv('Prompt', c['prompt']),
              if ('${c['full_prompt'] ?? ''}'.isNotEmpty &&
                  c['full_prompt'] != c['prompt'])
                kv('Prompt sent (with brief)', c['full_prompt']),
              kv('Model', c['model']),
              if (describeSettings(c['settings']) case final st
                  when st.isNotEmpty)
                kv('Settings', st),
              if (usage != null)
                kv(
                  'Cost',
                  '${money(costOf(usage))} · ${billingState(usage)} · '
                      '${tokens(usage['total_tokens'] as num)} tokens',
                ),
            ],
            kv('Created by', c['author_email']),
            kv('Created', fmtDateTime(c['created'])),
            if (c['kind'] != 'text')
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final bytes = await loadContentBytes(s, c);
                    final path = await downloadBytes(
                      bytes,
                      '${c['file']?['filename'] ?? 'content-${c['id']}'}',
                      contentMime(c),
                    );
                    if (path != null && ctx.mounted) {
                      showInfo(ctx, 'Saved to $path');
                    }
                  },
                  icon: const Icon(Icons.download),
                  label: const Text('Download'),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}
