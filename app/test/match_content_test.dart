import 'package:ad_agency_studio/widgets/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final contents = [
    {'id': 9, 'prompt': 'Red apple product photo', 'text_output': null},
    {
      'id': 12,
      'prompt': 'Spring sale caption',
      'text_output': 'Fresh deals #1 in town',
    },
    {'id': 13, 'prompt': 'Spring launch caption', 'text_output': ''},
  ];
  List<Object?> ids(String q) =>
      matchContent(contents, q).map((c) => c['id']).toList();

  test('copied reference selects by id', () {
    expect(ids(contentRef(contents[0])), [9]);
    expect(ids('#12'), [12]);
  });
  test('prompt words and pasted text match', () {
    expect(ids('spring'), [12, 13]);
    expect(ids('launch'), [13]);
    expect(ids('Fresh deals #1 in town'), [12]);
    expect(ids('nothing like this'), isEmpty);
    expect(ids('#1 in town'), [12]);
    expect(ids('Content #12'), [12]);
    expect(ids('Content #9 in town'), isEmpty);
    expect(ids('Freshdeals #1 intown'), [12]);
  });
}
