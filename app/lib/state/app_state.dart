import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:trailbase/trailbase.dart';

import '../config.dart';
import '../services/openrouter.dart';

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
  List<Rec> memberships = [];
  List<Rec> agencies = [];
  List<Rec> pendingInvites = [];
  Rec? agency;
  bool loading = true;

  /// Effective OpenRouter key of the active agency: its own key, else the platform key.
  String? openRouterKey;
  String keySource = '';

  /// Models approved by platform admins, per media type, for all agencies.
  Map<ContentKind, List<String>> approvedModels = {};

  /// Bumped on every refresh so open screens reload their data.
  int refreshTick = 0;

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

  OpenRouterService? get openRouter {
    final key = openRouterKey;
    if (agency == null || key == null || key.isEmpty) return null;
    return OpenRouterService(key);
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

  Future<void> _loadAgencyKey() async {
    final id = agencyId;
    String? key;
    var source = '';
    if (id != null) {
      try {
        final r = await api('agency_openrouter').read(RecordId.integer(id));
        key = r['openrouter_key'] as String?;
        source = '${r['key_source'] ?? ''}';
      } catch (_) {}
    }
    if (id != agencyId) return;
    openRouterKey = key;
    keySource = source;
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
    userId = null;
    email = '';
    isAdmin = false;
    memberships = [];
    agencies = [];
    pendingInvites = [];
    agency = null;
    openRouterKey = null;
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
    await refresh();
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
    final prevId = agency?['id'] ?? _prefs?.getInt('agency_id');
    final selectable = isAdmin
        ? agencies
        : agencies
              .where((a) => memberships.any((m) => m['agency_id'] == a['id']))
              .toList();
    agency =
        selectable.where((a) => a['id'] == prevId).firstOrNull ??
        (isAdmin ? null : selectable.firstOrNull);
    await Future.wait([loadApprovedModels(), _loadAgencyKey()]);
    refreshTick++;
    notifyListeners();
  }

  void selectAgency(Rec? a) {
    agency = a;
    if (a != null) _prefs?.setInt('agency_id', a['id']);
    openRouterKey = null;
    notifyListeners();
    _loadAgencyKey().then((_) => notifyListeners());
  }

  Future<void> reloadAgency() async {
    if (agency == null) return;
    agency = await api('agencies').read(RecordId.integer(agency!['id']));
    final i = agencies.indexWhere((a) => a['id'] == agency!['id']);
    if (i >= 0) agencies[i] = agency!;
    await _loadAgencyKey();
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
