import 'package:ad_agency_studio/services/openrouter.dart';
import 'package:ad_agency_studio/widgets/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses OpenRouter text and image usage', () {
    final text = Usage.fromJson({
      'prompt_tokens': 10,
      'completion_tokens': 20,
      'total_tokens': 30,
      'cost': 0.0012,
    }, generationId: 'gen-1');
    expect(text.totalTokens, 30);
    expect(text.cost, 0.0012);
    expect(text.generationId, 'gen-1');

    final image = Usage.fromJson({'input_tokens': 5, 'output_tokens': 7});
    expect(image.promptTokens, 5);
    expect(image.completionTokens, 7);
    expect(image.cost, 0);
  });

  test('formats money and epochs', () {
    expect(money(12.5), '\$12.50');
    expect(money(0.0005), '\$0.0005');
    expect(toEpoch(fromEpoch(1700000000)), 1700000000);
  });
}
