import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:trailbase/trailbase.dart';

import 'app_state.dart';

/// Applies a record-subscription event to [items] (newest first). Returns null
/// when events were lost and the list must be reloaded.
List<Rec>? applyAnnouncementEvent(List<Rec> items, Event e) => switch (e) {
  InsertEvent(:final value) => [
    value,
    ...items.where((a) => a['id'] != value['id']),
  ]..sort((a, b) => (b['created'] as int).compareTo(a['created'] as int)),
  UpdateEvent(:final value) => [
    for (final a in items) a['id'] == value['id'] ? value : a,
  ],
  DeleteEvent(:final value) =>
    items.where((a) => a['id'] != value['id']).toList(),
  ErrorEvent(:final status) =>
    status == ErrorEvent.statusEventLoss ? null : items,
};

bool isOwnAnnouncement(Rec a, String email) =>
    '${a['author_email']}'.toLowerCase() == email.toLowerCase();

int unreadAnnouncements(List<Rec> items, int seenUntil, String email) => items
    .where(
      (a) => (a['created'] as int) > seenUntil && !isOwnAnnouncement(a, email),
    )
    .length;

/// Live agency announcements: loaded once, then kept current through a
/// TrailBase record subscription (server-sent events) on the `announcements` API.
class Announcements extends ChangeNotifier {
  Announcements(this._app);

  final AppState _app;
  final _arrivals = StreamController<Rec>.broadcast();

  List<Rec> items = [];
  int seenUntil = 0;
  bool connected = false;
  int? _readId;
  int _gen = 0;
  StreamSubscription<Event>? _sub;
  Timer? _retry;

  /// Announcements from others that arrived live, for a heads-up notice.
  Stream<Rec> get arrivals => _arrivals.stream;

  int get unread => unreadAnnouncements(items, seenUntil, _app.email);

  Future<void> start() async {
    final gen = ++_gen;
    _retry?.cancel();
    await _sub?.cancel();
    _sub = null;
    try {
      // Subscribe before loading so nothing posted in between is missed.
      final stream = await _app.api('announcements').subscribeAll();
      if (gen != _gen) {
        // Stopped (e.g. signed out) mid-handshake: close this connection.
        await stream.listen(null).cancel();
        return;
      }
      _sub = stream.listen(
        (e) => _onEvent(gen, e),
        onError: (_) => _reconnect(gen),
        onDone: () => _reconnect(gen),
      );
      // Default (id) order keeps cursor paging; sort newest first locally.
      final rows = await _app.listAll('announcements')
        ..sort((a, b) => (b['created'] as int).compareTo(a['created'] as int));
      final reads = await _app.listAll('announcement_reads');
      if (gen != _gen) return;
      items = rows;
      _readId = reads.firstOrNull?['id'] as int?;
      seenUntil = (reads.firstOrNull?['seen_until'] as int?) ?? 0;
      connected = true;
      notifyListeners();
    } catch (_) {
      _reconnect(gen);
    }
  }

  /// The TrailBase client caches subscription handshakes per URL, including
  /// failed or pending ones; drop them so the next attempt connects afresh.
  void _dropCachedStream() {
    // ignore: invalid_use_of_visible_for_testing_member
    _app.client.cache.removeWhere(
      (k, _) => k.contains('/announcements/subscribe/'),
    );
  }

  void _reconnect(int gen) {
    if (gen != _gen) return;
    _dropCachedStream();
    connected = false;
    notifyListeners();
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 5), () {
      if (gen == _gen) start();
    });
  }

  void _onEvent(int gen, Event e) {
    if (gen != _gen) return;
    final next = applyAnnouncementEvent(items, e);
    if (next == null) {
      start();
      return;
    }
    items = next;
    if (e is InsertEvent && !isOwnAnnouncement(e.value, _app.email)) {
      _arrivals.add(e.value);
    }
    notifyListeners();
  }

  void stop() {
    _gen++;
    _retry?.cancel();
    _sub?.cancel();
    _sub = null;
    _dropCachedStream();
    items = [];
    seenUntil = 0;
    _readId = null;
    connected = false;
    notifyListeners();
  }

  Future<void> markAllRead() async {
    if (items.isEmpty) return;
    final latest = items.first['created'] as int;
    if (latest <= seenUntil) return;
    seenUntil = latest;
    notifyListeners();
    final api = _app.api('announcement_reads');
    if (_readId != null) {
      await api.update(RecordId.integer(_readId!), {'seen_until': latest});
    } else {
      try {
        final id = await api.create({
          'user': _app.userId,
          'seen_until': latest,
        });
        _readId = int.parse(id.toString());
      } catch (_) {
        // Another session created the marker first; update that one instead.
        final mine = (await _app.listAll('announcement_reads')).firstOrNull;
        if (mine == null) rethrow;
        _readId = mine['id'] as int;
        await api.update(RecordId.integer(_readId!), {'seen_until': latest});
      }
    }
  }

  /// Posts to the selected agency, or to everyone when [platform] (admin only).
  Future<void> post(String title, String body, {bool platform = false}) =>
      _app.api('announcements').create({
        'agency_id': platform ? null : _app.agencyId,
        'author': _app.userId,
        'author_email': _app.email,
        'title': title.trim(),
        'body': body.trim(),
      });

  Future<void> delete(Rec a) async {
    await _app.api('announcements').delete(RecordId.integer(a['id']));
    items = items.where((x) => x['id'] != a['id']).toList();
    notifyListeners();
  }

  /// Admin clean-up: deletes every announcement on the platform.
  Future<void> deleteAll() async {
    final all = await _app.listAll('announcements');
    for (final a in all) {
      await _app.api('announcements').delete(RecordId.integer(a['id']));
    }
    items = [];
    notifyListeners();
  }

  @override
  void dispose() {
    stop();
    _arrivals.close();
    super.dispose();
  }
}
