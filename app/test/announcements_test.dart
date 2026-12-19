import 'package:ad_agency_studio/state/announcements.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trailbase/trailbase.dart';

Map<String, dynamic> ann(int id, int created, [String by = 'm@x.com']) => {
  'id': id,
  'created': created,
  'author_email': by,
  'title': 't$id',
};

void main() {
  test('insert keeps newest first and replaces duplicates', () {
    final items = [ann(2, 20), ann(1, 10)];
    final next = applyAnnouncementEvent(items, InsertEvent(1, ann(3, 30)))!;
    expect(next.map((a) => a['id']), [3, 2, 1]);
    final again = applyAnnouncementEvent(next, InsertEvent(2, ann(3, 30)))!;
    expect(again.length, 3);
  });

  test('update and delete', () {
    final items = [ann(2, 20), ann(1, 10)];
    final upd = applyAnnouncementEvent(
      items,
      UpdateEvent(1, {...ann(1, 10), 'title': 'new'}),
    )!;
    expect(upd.last['title'], 'new');
    final del = applyAnnouncementEvent(upd, DeleteEvent(2, ann(2, 20)))!;
    expect(del.map((a) => a['id']), [1]);
  });

  test('event loss asks for a reload; other errors keep the list', () {
    final items = [ann(1, 10)];
    expect(
      applyAnnouncementEvent(
        items,
        ErrorEvent(1, ErrorEvent.statusEventLoss, null),
      ),
      isNull,
    );
    expect(
      applyAnnouncementEvent(
        items,
        ErrorEvent(1, ErrorEvent.statusForbidden, null),
      ),
      items,
    );
  });

  test('unread counts newer announcements from others only', () {
    final items = [ann(3, 30, 'me@x.com'), ann(2, 20), ann(1, 10)];
    expect(unreadAnnouncements(items, 0, 'ME@x.com'), 2);
    expect(unreadAnnouncements(items, 15, 'me@x.com'), 1);
    expect(unreadAnnouncements(items, 30, 'me@x.com'), 0);
  });
}
