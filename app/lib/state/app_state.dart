import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trailbase/trailbase.dart';

import '../config.dart';
import '../services/openrouter.dart';
import 'announcements.dart';

typedef Rec = Map<String, dynamic>;

enum Role { admin, manager, artist }

/// Global session state: TrailBase client, signed-in user and active agency.
class AppState extends ChangeNotifier {
  static const _tokensKey = 'trailbase_tokens';

  late Client client;
  SharedPreferences? _prefs;

  String? userId;
  String email = '';
  bool isAdmin = false;

  /// Signed in with a manager-set temporary password that must be replaced first.
  bool mustChangePassword = false;
  List<Rec> memberships = [];
  List<Rec> agencies = [];
  List<Rec> pendingInvites = [];
  Map<int, String> inviteAgencyNames = {};
  Rec? agency;
  bool loading = true;

  /// Models approved by platform admins, per media type, for all agencies.
  Map<ContentKind, List<String>> approvedModels = {};

  /// Bumped on every refresh so open screens reload their data.
  int refreshTick = 0;

  late final announcements = Announcements(this);

  Role? get role {
    if (agency == null) return isAdmin ? Role.admin : null;
    final m = memberships.where((m) => m['agency_id'] == agency!['id']);
    if (m.isNotEmpty) {
      return m.first['role'] == 'manager' ? Role.manager : Role.artist;
    }
    return isAdmin ? Role.admin : null;
  }

  bool get isManager => role == Role.manager;
  int? get agencyId => agency?['id'] as int?;
  bool get signedIn => userId != null;

  /// OpenRouter client for a customer's own key (each customer is billed separately by
  /// OpenRouter). Null when the customer has no key yet.
  Future<OpenRouterService?> openRouterFor(int customerId) async {
    final r = await api('customer_keys_view')
        .read(RecordId.integer(customerId));
    final key = '${r['openrouter_key'] ?? ''}'.trim();
    return key.isEmpty ? null : OpenRouterService(key);
  }

  Future<void> loadApprovedModels() async {
    final rows = await listAll('model_filters', order: ['model_id']);
    approvedModels = {
      for (final k in ContentKind.values)
        k: [
          for (final r in rows)
            if (r['kind'] == k.name) '${r['model_id']}',
        ],
    };
    notifyListeners();
  }

  RecordApi api(String name) => client.records(name);

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    final saved = _prefs!.getString(_tokensKey);
    client = Client(trailbaseUrl, onAuthChange: _onAuthChange);
    if (saved != null) {
      try {
        final j = jsonDecode(saved);
        client = await Client.withTokens(
          trailbaseUrl,
          Tokens(j['auth'], j['refresh'], j['csrf']),
          onAuthChange: _onAuthChange,
        );
        await _loadSession();
      } catch (_) {
        await _prefs!.remove(_tokensKey);
        client = Client(trailbaseUrl, onAuthChange: _onAuthChange);
      }
    }
    loading = false;
    notifyListeners();
  }

  void _onAuthChange(Client c, Tokens? t) {
    if (t == null) {
      _prefs?.remove(_tokensKey);
    } else {
      _prefs?.setString(
        _tokensKey,
        jsonEncode({'auth': t.auth, 'refresh': t.refresh, 'csrf': t.csrf}),
      );
    }
  }

  Future<void> login(String email, String password) async {
    await client.login(email.trim(), password);
    _onAuthChange(client, client.tokens());
    await _loadSession();
    notifyListeners();
  }

  Future<void> register(String email, String password) =>
      client.register(email: email.trim(), password: password);

  Future<void> logout() async {
    try {
      await client.logout();
    } catch (_) {}
    _onAuthChange(client, null);
    announcements.stop();
    userId = null;
    email = '';
    isAdmin = false;
    mustChangePassword = false;
    memberships = [];
    agencies = [];
    pendingInvites = [];
    inviteAgencyNames = {};
    agency = null;
    approvedModels = {};
    notifyListeners();
  }

  Future<void> _loadSession() async {
    final u = client.user();
    if (u == null) throw StateError('Not signed in');
    userId = u.id;
    email = u.email ?? '';
    final me = await api('me').read(RecordId.parse(u.id));
    isAdmin = me['admin'] == 1;
    mustChangePassword = await _hasTemporaryPassword();
    await refresh();
    announcements.start();
  }

  Future<bool> _hasTemporaryPassword() async {
    try {
      final r = await client.fetch('/api/agency/me/password-status');
      return jsonDecode(r.body)['must_change'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Signs in with the manager's temporary password and replaces it with [next].
  Future<void> activateInvitedLogin(
    String email,
    String temporary,
    String next,
  ) async {
    await client.login(email.trim(), temporary);
    _onAuthChange(client, client.tokens());
    await changePassword(temporary, next);
  }

  /// Reloads memberships, visible agencies and pending invites.
  Future<void> refresh() async {
    final allMembers = await listAll('members');
    memberships = allMembers.where((m) => m['user'] == userId).toList();
    agencies = await listAll('agencies', order: ['name']);
    final invites = await listAll('invites');
    pendingInvites = invites
        .where(
          (i) =>
              i['accepted'] == 0 &&
              '${i['email']}'.toLowerCase() == email.toLowerCase(),
        )
        .toList();
    inviteAgencyNames = {
      for (final a
          in pendingInvites.isEmpty
              ? const <Rec>[]
              : await listAll('agency_names'))
        a['id'] as int: '${a['name']}',
    };
    final prevId = agency?['id'] ?? _prefs?.getInt('agency_id');
    final selectable = isAdmin
        ? agencies
        : agencies
              .where((a) => memberships.any((m) => m['agency_id'] == a['id']))
              .toList();
    agency =
        selectable.where((a) => a['id'] == prevId).firstOrNull ??
        (isAdmin ? null : selectable.firstOrNull);
    await loadApprovedModels();
    refreshTick++;
    notifyListeners();
  }

  void selectAgency(Rec? a) {
    agency = a;
    if (a != null) _prefs?.setInt('agency_id', a['id']);
    notifyListeners();
  }

  Future<void> reloadAgency() async {
    if (agency == null) return;
    agency = await api('agencies').read(RecordId.integer(agency!['id']));
    final i = agencies.indexWhere((a) => a['id'] == agency!['id']);
    if (i >= 0) agencies[i] = agency!;
    notifyListeners();
  }

  Future<void> acceptInvite(Rec invite) async {
    await api('members').create({
      'agency_id': invite['agency_id'],
      'user': userId,
      'role': invite['role'],
      'email': email,
    });
    await refresh();
    final a = agencies.where((a) => a['id'] == invite['agency_id']).firstOrNull;
    if (a != null) selectAgency(a);
  }

  /// Fetches all pages of a record API.
  Future<List<Rec>> listAll(
    String name, {
    List<FilterBase>? filters,
    List<String>? order,
  }) async {
    final out = <Rec>[];
    String? cursor;
    while (true) {
      final resp = await api(name).list(
        pagination: Pagination(limit: 256, cursor: cursor),
        filters: filters,
        order: order,
      );
      out.addAll(resp.records);
      if (resp.records.length < 256 || resp.cursor == null) break;
      cursor = resp.cursor;
    }
    return out;
  }

  List<FilterBase> agencyFilter() => [
    Filter(column: 'agency_id', value: '$agencyId'),
  ];

  /// Downloads a file column with the user's auth headers.
  Future<List<int>> downloadFile(
    String apiName,
    Object id,
    String column,
  ) async {
    final resp = await client.fetch(
      '/api/records/v1/$apiName/$id/file/$column',
    );
    return resp.bodyBytes;
  }

  /// Creates a verified account via the TrailBase admin API (admins only).
  /// Creates a verified login for an artist with a pending invitation (no email needed).
  /// Returns false, changing nothing, when the email already has an account.
  Future<bool> createArtistLogin(String email, String password) async {
    final String body;
    try {
      final r = await client.fetch(
        '/api/agency/team/artist-login',
        method: Method.post,
        body: jsonEncode({
          'agency_id': agencyId,
          'email': email.trim(),
          'password': password,
        }),
      );
      body = r.body;
    } on HttpException catch (e) {
      // A route no handler serves: TrailBase answers 403 with no message, or 404/405
      // when it also serves the web app.
      if ((e.status == 403 && (e.message ?? '').isEmpty) ||
          e.status == 404 && (e.message ?? '').isEmpty ||
          e.status == 405) {
        throw Exception(
          'The invitation was saved, but the server could not create the login: it is '
          'running outdated handlers. Update the server (README, "Updating"), then use '
          'the key button on the pending invitation.',
        );
      }
      rethrow;
    }
    return jsonDecode(body)['existing_account'] != true;
  }

  Future<void> changePassword(String current, String next) async {
    await client.fetch(
      '/api/auth/v1/change_password',
      method: Method.post,
      body: jsonEncode({
        'old_password': current,
        'new_password': next,
        'new_password_repeat': next,
      }),
    );
    // TrailBase ends every session on a password change; sign back in with the new one.
    await login(client.user()?.email ?? email, next);
  }

  Future<void> adminCreateUser(String email, String password) async {
    await client.fetch(
      '/api/_admin/user',
      method: Method.post,
      body: jsonEncode({
        'email': email.trim(),
        'password': password,
        'verified': true,
        'admin': false,
      }),
    );
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
