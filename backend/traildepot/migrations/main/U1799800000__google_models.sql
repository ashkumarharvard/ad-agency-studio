-- Best, mid-priced and low-cost models per media type (Artificial Analysis, Dec 2026):
-- Google's own set, plus the leaders across providers.
INSERT OR IGNORE INTO model_filters (kind, model_id) VALUES
  ('text', 'google/gemini-4-neon'),
  ('text', 'google/gemini-helium'),
  ('text', 'google/gemini-3.5-flash-lite'),
  ('image', 'google/gemini-nano-banana-3'),
  ('image', 'google/gemini-nano-banana-2.1'),
  ('image', 'google/gemini-3.1-flash-lite-image'),
  ('video', 'google/veo-3.1'),
  ('video', 'google/veo-3.1-fast'),
  ('video', 'google/veo-3.1-lite'),
  ('text', 'anthropic/claude-opus-5.6'),
  ('text', 'openai/gpt-6.2-sol'),
  ('text', 'openai/gpt-6-luna'),
  ('image', 'openai/gpt-image-2.6-sunburst'),
  ('video', 'alibaba/happywan'),
  ('video', 'alibaba/wan-3.0');

-- No longer offered by OpenRouter.
DELETE FROM model_filters WHERE model_id = 'anthropic/claude-3.5-haiku';
