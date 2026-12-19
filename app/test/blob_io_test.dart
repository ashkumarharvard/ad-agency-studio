import 'package:ad_agency_studio/services/blob_io.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('safeFilename keeps only a plain file name', () {
    expect(safeFilename('../../.bashrc'), 'bashrc');
    expect(safeFilename('/etc/passwd'), 'passwd');
    expect(safeFilename(r'..\..\evil.png'), 'evil.png');
    expect(safeFilename('a/..'), 'download');
    expect(safeFilename('ad.mp4'), 'ad.mp4');
  });
}
