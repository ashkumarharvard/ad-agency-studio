import 'package:material_ui/material_ui.dart';

import '../state/app_state.dart';
import '../theme/brand.dart';
import '../widgets/adaptive.dart';
import '../widgets/announcements.dart';
import '../widgets/common.dart';
import 'admin_overview_screen.dart';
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
  final IconData selectedIcon;
  final String section;

  /// Primary destinations go in the bottom bar and the rail.
  final bool primary;
  final Widget Function() build;
  const _Dest(
    this.label,
    this.icon,
    this.selectedIcon,
    this.section,
    this.build, {
    this.primary = false,
  });
}

/// Bottom bars hold at most five items: four destinations plus More.
const _maxBarItems = 5;

/// Material 3 adaptive navigation:
/// - compact (<600): top app bar, bottom navigation bar, More opens a modal drawer
/// - medium/expanded (600–1199): navigation rail with a menu button for the modal drawer
/// - large (≥1200): standard navigation drawer, always open
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final _scaffold = GlobalKey<ScaffoldState>();
  String _selected = '';
  bool _drawerOpen = false;

  /// The page moves between layouts when the window crosses a size class; a global
  /// key keeps its state (e.g. an unsaved generation) instead of rebuilding it.
  GlobalKey _bodyKey = GlobalKey();
  String _bodyId = '';

  List<_Dest> _destinations(AppState s) {
    final role = s.role;
    final member = role == Role.manager || role == Role.artist;
    return [
      if (s.isAdmin) ...[
        _Dest(
          'Overview',
          Icons.insights_outlined,
          Icons.insights,
          'Platform',
          () => const AdminOverviewScreen(),
          primary: true,
        ),
        _Dest(
          'Agencies',
          Icons.admin_panel_settings_outlined,
          Icons.admin_panel_settings,
          'Platform',
          () => const AdminScreen(),
          primary: true,
        ),
        _Dest(
          'Models',
          Icons.tune_outlined,
          Icons.tune,
          'Platform',
          () => const ModelsScreen(),
          primary: !member,
        ),
        if (role == Role.admin)
          _Dest(
            'Feedback',
            Icons.star_outline,
            Icons.star,
            'Platform',
            () => const FeedbackScreen(),
            primary: true,
          ),
        _Dest(
          'Platform settings',
          Icons.settings_applications_outlined,
          Icons.settings_applications,
          'Platform',
          () => const PlatformSettingsScreen(),
          primary: !member,
        ),
      ],
      if (member) ...[
        _Dest(
          'Generate',
          Icons.auto_awesome_outlined,
          Icons.auto_awesome,
          'Create',
          () => const GenerateScreen(),
          primary: true,
        ),
        _Dest(
          'Library',
          Icons.photo_library_outlined,
          Icons.photo_library,
          'Create',
          () => const LibraryScreen(),
          primary: true,
        ),
        _Dest(
          'Calendar',
          Icons.calendar_month_outlined,
          Icons.calendar_month,
          'Create',
          () => const CalendarScreen(),
          primary: true,
        ),
        _Dest(
          'Campaigns',
          Icons.campaign_outlined,
          Icons.campaign,
          'Manage',
          () => const CampaignsScreen(),
          primary: true,
        ),
        _Dest(
          'Customers',
          Icons.storefront_outlined,
          Icons.storefront,
          'Manage',
          () => const CustomersScreen(),
        ),
        if (role == Role.manager) ...[
          _Dest(
            'Team',
            Icons.group_outlined,
            Icons.group,
            'Manage',
            () => const TeamScreen(),
          ),
          _Dest(
            'Social accounts',
            Icons.share_outlined,
            Icons.share,
            'Manage',
            () => const SocialScreen(),
          ),
        ],
        _Dest(
          'Usage',
          Icons.insights_outlined,
          Icons.insights,
          'Account',
          () => const UsageScreen(),
        ),
        if (role == Role.manager) ...[
          _Dest(
            'Billing & credits',
            Icons.credit_card_outlined,
            Icons.credit_card,
            'Account',
            () => const BillingScreen(),
          ),
          _Dest(
            'Settings',
            Icons.settings_outlined,
            Icons.settings,
            'Account',
            () => const SettingsScreen(),
          ),
        ],
        _Dest(
          'Feedback',
          Icons.star_outline,
          Icons.star,
          'Account',
          () => const FeedbackScreen(),
        ),
      ],
      if (s.pendingInvites.isNotEmpty || (role == null && !s.isAdmin))
        _Dest(
          'Invitations',
          Icons.mail_outline,
          Icons.mail,
          'Account',
          () => const InvitesScreen(),
          primary: role == null && !s.isAdmin,
        ),
    ];
  }

  /// Bar/rail destinations: all of them when they fit, else the primary ones.
  List<_Dest> _barDests(List<_Dest> dests) {
    if (dests.length <= _maxBarItems) return dests;
    return dests.where((d) => d.primary).take(_maxBarItems - 1).toList();
  }

  void _go(_Dest d) => setState(() => _selected = d.label);

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final dests = _destinations(s);
    var index = dests.indexWhere((d) => d.label == _selected);
    if (index < 0) index = 0;
    final current = dests[index];
    final size = WindowSize.of(context);
    final bar = _barDests(dests);
    final hasMore = bar.length < dests.length;

    final bodyId = '${current.label}-${s.agencyId}-${s.refreshTick}';
    if (bodyId != _bodyId) {
      _bodyId = bodyId;
      _bodyKey = GlobalKey();
    }
    final body = KeyedSubtree(key: _bodyKey, child: current.build());

    Widget drawer({required bool modal}) => NavigationDrawer(
      selectedIndex: index,
      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
      onDestinationSelected: (i) {
        _go(dests[i]);
        if (modal) Navigator.pop(context);
      },
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 16, 8),
          child: Row(
            children: [
              const BrandMark(size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Ad Agency Studio',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(color: Brand.navForeground),
                ),
              ),
            ],
          ),
        ),
        for (final (i, d) in dests.indexed) ...[
          if (i == 0 || dests[i - 1].section != d.section) ...[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.fromLTRB(28, 8, 28, 0),
                child: Divider(color: Colors.white24),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(28, 12, 16, 8),
              child: Text(
                d.section.toUpperCase(),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Brand.navMuted,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
          NavigationDrawerDestination(
            icon: Icon(d.icon),
            selectedIcon: Icon(d.selectedIcon),
            label: Text(d.label),
          ),
        ],
        const SizedBox(height: 16),
      ],
    );

    final appBar = AppBar(
      // Compact windows name the current page here; wider ones show it in the page header.
      title: Text(
        size.isCompact ? current.label : 'Ad Agency Studio',
        overflow: TextOverflow.ellipsis,
      ),
      automaticallyImplyLeading: false,
      // The permanent drawer carries the logo; narrower layouts show it here.
      leading: size.index < WindowSize.large.index
          ? const Padding(
              padding: EdgeInsets.only(left: 12),
              child: Center(child: BrandMark(size: 36)),
            )
          : null,
      leadingWidth: 48,
      titleSpacing: size.index < WindowSize.large.index ? 12 : size.margin,
      actionsPadding: EdgeInsets.only(right: size.margin - 8),
      actions: [
        _AgencyPicker(compact: size.isCompact),
        const SizedBox(width: 8),
        const AnnouncementsButton(),
        const SizedBox(width: 8),
        const _AccountMenu(),
      ],
    );

    // Back on Android returns to the first page before leaving the app.
    Widget scaffold;
    if (size.isCompact) {
      final barIndex = bar.indexOf(current);
      scaffold = Scaffold(
        key: _scaffold,
        appBar: appBar,
        drawer: hasMore ? drawer(modal: true) : null,
        onDrawerChanged: (open) => setState(() => _drawerOpen = open),
        body: body,
        bottomNavigationBar: bar.length < 2
            ? null
            : NavigationBar(
                selectedIndex: barIndex < 0 ? bar.length : barIndex,
                labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                onDestinationSelected: (i) => i < bar.length
                    ? _go(bar[i])
                    : _scaffold.currentState?.openDrawer(),
                destinations: [
                  for (final d in bar)
                    NavigationDestination(
                      icon: Icon(d.icon),
                      selectedIcon: Icon(d.selectedIcon),
                      label: d.label,
                      tooltip: d.label,
                    ),
                  if (hasMore)
                    const NavigationDestination(
                      icon: Icon(Icons.menu),
                      label: 'More',
                      tooltip: 'All pages',
                    ),
                ],
              ),
      );
    } else if (size.index < WindowSize.large.index) {
      final railIndex = bar.indexOf(current);
      scaffold = Scaffold(
        key: _scaffold,
        appBar: appBar,
        drawer: hasMore ? drawer(modal: true) : null,
        onDrawerChanged: (open) => setState(() => _drawerOpen = open),
        body: SafeArea(
          top: false,
          child: Row(
            children: [
              // The rail scrolls on its own, not with the page's primary scroll view.
              PrimaryScrollController.none(
                child: NavigationRail(
                  scrollable: true,
                  selectedIndex: railIndex < 0 ? null : railIndex,
                  labelType: NavigationRailLabelType.all,
                  groupAlignment: -1,
                  leading: hasMore
                      ? Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: IconButton(
                            tooltip: 'All pages',
                            color: Brand.navForeground,
                            icon: const Icon(Icons.menu),
                            onPressed: () =>
                                _scaffold.currentState?.openDrawer(),
                          ),
                        )
                      : null,
                  onDestinationSelected: (i) => _go(bar[i]),
                  destinations: [
                    for (final d in bar)
                      NavigationRailDestination(
                        icon: Icon(d.icon),
                        selectedIcon: Icon(d.selectedIcon),
                        label: Text(d.label),
                      ),
                  ],
                ),
              ),
              Expanded(child: body),
            ],
          ),
        ),
      );
    } else {
      scaffold = Scaffold(
        key: _scaffold,
        appBar: appBar,
        body: Row(
          children: [
            SizedBox(width: 300, child: drawer(modal: false)),
            Expanded(child: body),
          ],
        ),
      );
    }
    // The large layout has no modal drawer, so a drawer left open while widening is gone.
    final drawerOpen = _drawerOpen && size.index < WindowSize.large.index;
    return PopScope(
      canPop: index == 0 && !drawerOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (drawerOpen) {
          _scaffold.currentState?.closeDrawer();
        } else {
          _go(dests.first);
        }
      },
      child: scaffold,
    );
  }
}

class _AgencyPicker extends StatelessWidget {
  final bool compact;
  const _AgencyPicker({required this.compact});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final agencies = s.isAdmin
        ? s.agencies
        : s.agencies
              .where((a) => s.memberships.any((m) => m['agency_id'] == a['id']))
              .toList();
    if (agencies.isEmpty) return const SizedBox();
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compact ? 140 : 240),
      child: DropdownButton<int?>(
        value: s.agencyId,
        isExpanded: compact,
        // Menu items wrap instead of truncating, so similar long names stay distinguishable.
        itemHeight: null,
        borderRadius: BorderRadius.circular(Brand.radius),
        iconEnabledColor: Brand.navForeground,
        selectedItemBuilder: (context) => [
          if (s.isAdmin)
            const Text(
              'All agencies',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Brand.navForeground),
            ),
          for (final a in agencies)
            Text(
              a['name'],
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Brand.navForeground),
            ),
        ],
        hint: const Text(
          'Select agency',
          style: TextStyle(color: Brand.navMuted),
        ),
        underline: const SizedBox(),
        items: [
          if (s.isAdmin)
            const DropdownMenuItem(value: null, child: Text('All agencies')),
          for (final a in agencies)
            DropdownMenuItem(value: a['id'] as int, child: Text(a['name'])),
        ],
        onChanged: (id) =>
            s.selectAgency(agencies.where((a) => a['id'] == id).firstOrNull),
      ),
    );
  }
}

/// Account button: email, role, Refresh, Change password and Sign out in one menu.
class _AccountMenu extends StatelessWidget {
  const _AccountMenu();

  Future<void> _changePassword(BuildContext context) async {
    final s = AppScope.read(context);
    final current = TextEditingController();
    final next = TextEditingController();
    final form = GlobalKey<FormState>();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Change password'),
        content: Form(
          key: form,
          child: DialogForm(
            width: 400,
            children: [
              TextFormField(
                controller: current,
                obscureText: true,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Current password',
                ),
              ),
              TextFormField(
                controller: next,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'New password (min 8 chars)',
                ),
                validator: (v) =>
                    (v ?? '').length < 8 ? 'Use at least 8 characters' : null,
              ),
              TextFormField(
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Repeat new password',
                ),
                validator: (v) =>
                    v != next.text ? 'Passwords don\'t match' : null,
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
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(c, true);
            },
            child: const Text('Change'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    await guard(
      context,
      () => s.changePassword(current.text, next.text),
      success: 'Password changed',
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return MenuAnchor(
      alignmentOffset: const Offset(-200, 4),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.email, style: Theme.of(context).textTheme.titleSmall),
              if (s.role != null)
                Text(
                  s.role!.name[0].toUpperCase() + s.role!.name.substring(1),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        MenuItemButton(
          leadingIcon: const Icon(Icons.refresh),
          onPressed: s.refresh,
          child: const Text('Refresh'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.password),
          onPressed: () => _changePassword(context),
          child: const Text('Change password'),
        ),
        MenuItemButton(
          leadingIcon: const Icon(Icons.logout),
          onPressed: s.logout,
          child: const Text('Sign out'),
        ),
      ],
      builder: (context, menu, _) => IconButton(
        tooltip: 'Account: ${s.email}',
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        icon: CircleAvatar(
          radius: 16,
          backgroundColor: Brand.gold,
          foregroundColor: Brand.ink,
          child: Text(
            s.email.isEmpty ? '?' : s.email[0].toUpperCase(),
            style: const TextStyle(fontSize: 14),
          ),
        ),
      ),
    );
  }
}
