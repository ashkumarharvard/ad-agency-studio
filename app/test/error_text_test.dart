import 'package:ad_agency_studio/widgets/common.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:trailbase/trailbase.dart';

void main() {
  test('403 shows the server reason when there is one', () {
    expect(
      errorText(const HttpException(403, 'only agency managers can do this')),
      'Permission denied: only agency managers can do this',
    );
    expect(
      errorText(const HttpException(403, '')),
      'Permission denied (403): the server refused this request.',
    );
  });
}
