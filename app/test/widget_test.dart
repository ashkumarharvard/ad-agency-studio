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

  test('offers only admin-approved models, in approval order', () {
    const catalog = [
      OpenRouterModel('openai/gpt-4o-mini', 'GPT-4o-mini', r'$0.15 in'),
      OpenRouterModel('anthropic/claude-3.5-haiku', 'Claude 3.5 Haiku', ''),
      OpenRouterModel('google/gemini-2.5-flash', 'Gemini 2.5 Flash', ''),
    ];
    final out = OpenRouterModel.approved(catalog, [
      'google/gemini-2.5-flash',
      'openai/gpt-4o-mini',
      'new/model',
    ]);
    expect(out.map((m) => m.id), [
      'google/gemini-2.5-flash',
      'openai/gpt-4o-mini',
      'new/model',
    ]);
    expect(out[1].name, 'GPT-4o-mini');
    expect(out[2].name, 'new/model');
    expect(OpenRouterModel.approved(catalog, []), isEmpty);
  });
}
