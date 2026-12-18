import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import 'admin_screen.dart';
import 'billing_screen.dart';
import 'calendar_screen.dart';
import 'campaigns_screen.dart';
import 'feedback_screen.dart';
import 'generate_screen.dart';
import 'invites_screen.dart';
import 'library_screen.dart';
import 'models_screen.dart';
import 'platform_settings_screen.dart';
import 'customers_screen.dart';
import 'settings_screen.dart';
import 'social_screen.dart';
import 'team_screen.dart';
import 'usage_screen.dart';

class _Dest {
  final String label;
  final IconData icon;
  final Widget Function() build;
  const _Dest(this.label, this.icon, this.build);
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  String _selected = '';

  List<_Dest> _destinations(AppState s) {
    final role = s.role;
    return [
      if (s.isAdmin)
        _Dest(
          'Admin',
          Icons.admin_panel_settings_outlined,
          () => const AdminScreen(),
        ),
      if (s.isAdmin) ...[
        _Dest('Models', Icons.tune, () => const ModelsScreen()),
        if (role == Role.admin)
          _Dest('Feedback', Icons.star_outline, () => const FeedbackScreen()),
        _Dest(
          'Platform settings',
          Icons.settings_applications_outlined,
          () => const PlatformSettingsScreen(),
        ),
      ],
      if (role == Role.manager || role == Role.artist) ...[
        _Dest('Generate', Icons.auto_awesome, () => const GenerateScreen()),
        _Dest(
          'Library',
          Icons.photo_library_outlined,
          () => const LibraryScreen(),
        ),
        _Dest(
          'Customers',
          Icons.storefront_outlined,
          () => const CustomersScreen(),
        ),
        _Dest(
          'Campaigns',
          Icons.campaign_outlined,
          () => const CampaignsScreen(),
        ),
        _Dest(
          'Calendar',
          Icons.calendar_month_outlined,
          () => const CalendarScreen(),
        ),
        _Dest('Usage', Icons.insights_outlined, () => const UsageScreen()),
        _Dest('Feedback', Icons.star_outline, () => const FeedbackScreen()),
      ],
      if (role == Role.manager) ...[
        _Dest('Team', Icons.group_outlined, () => const TeamScreen()),
        _Dest(
          'Social accounts',
          Icons.share_outlined,
          () => const SocialScreen(),
        ),
        _Dest(
          'Billing & credits',
          Icons.credit_card,
          () => const BillingScreen(),
        ),
        _Dest(
          'Settings',
          Icons.settings_outlined,
          () => const SettingsScreen(),
        ),
      ],
      if (s.pendingInvites.isNotEmpty || (role == null && !s.isAdmin))
        _Dest('Invitations', Icons.mail_outline, () => const InvitesScreen()),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final dests = _destinations(s);
    var index = dests.indexWhere((d) => d.label == _selected);
    if (index < 0) index = 0;
    final current = dests[index];
    final memberAgencies = s.isAdmin
        ? s.agencies
        : s.agencies
              .where((a) => s.memberships.any((m) => m['agency_id'] == a['id']))
              .toList();

    // Phone widths keep only the menu, agency picker, Refresh and Sign out.
    final compact = MediaQuery.sizeOf(context).width < 600;
    final appBar = AppBar(
      title: compact ? null : const Text('Ad Agency Studio'),
      actions: [
        if (memberAgencies.isNotEmpty)
          Container(
            width: compact ? 150 : null,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: DropdownButton<int?>(
              value: s.agencyId,
              isExpanded: compact,
              // Menu items wrap instead of truncating, so similar long names stay distinguishable.
              itemHeight: null,
              selectedItemBuilder: (context) => [
                if (s.isAdmin)
                  const Text('All agencies', overflow: TextOverflow.ellipsis),
                for (final a in memberAgencies)
                  Text(a['name'], overflow: TextOverflow.ellipsis),
              ],
              hint: const Text('Select agency'),
              underline: const SizedBox(),
              items: [
                if (s.isAdmin)
                  const DropdownMenuItem(
                    value: null,
                    child: Text('All agencies'),
                  ),
                for (final a in memberAgencies)
                  DropdownMenuItem(
                    value: a['id'] as int,
                    child: Text(a['name']),
                  ),
              ],
              onChanged: (id) => s.selectAgency(
                memberAgencies.where((a) => a['id'] == id).firstOrNull,
              ),
            ),
          ),
        if (s.role != null && !compact)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Chip(label: Text(s.role!.name.toUpperCase())),
          ),
        if (!compact)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Center(child: Text(s.email)),
          ),
        IconButton(
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
          onPressed: () => s.refresh(),
        ),
        IconButton(
          tooltip: 'Sign out ${s.email}',
          icon: const Icon(Icons.logout),
          onPressed: () => s.logout(),
        ),
      ],
    );

    final body = KeyedSubtree(
      key: ValueKey('${current.label}-${s.agencyId}-${s.refreshTick}'),
      child: current.build(),
    );

    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth >= 900) {
          return Scaffold(
            appBar: appBar,
            body: Row(
              children: [
                SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: c.maxHeight - 64),
                    child: IntrinsicHeight(
                      child: NavigationRail(
                        extended: c.maxWidth >= 1200,
                        selectedIndex: index,
                        labelType: c.maxWidth >= 1200
                            ? NavigationRailLabelType.none
                            : NavigationRailLabelType.all,
                        onDestinationSelected: (i) =>
                            setState(() => _selected = dests[i].label),
                        destinations: [
                          for (final d in dests)
                            NavigationRailDestination(
                              icon: Icon(d.icon),
                              label: Text(d.label),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: body),
              ],
            ),
          );
        }
        return Scaffold(
          appBar: appBar,
          drawer: Drawer(
            child: ListView(
              children: [
                for (final d in dests)
                  ListTile(
                    leading: Icon(d.icon),
                    title: Text(d.label),
                    selected: d == current,
                    onTap: () {
                      setState(() => _selected = d.label);
                      Navigator.pop(context);
                    },
                  ),
              ],
            ),
          ),
          body: body,
        );
      },
    );
  }
}
