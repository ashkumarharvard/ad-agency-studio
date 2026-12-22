-- Google's best, mid-priced and low-cost model per media type (Artificial Analysis, Dec 2026).
INSERT OR IGNORE INTO model_filters (kind, model_id) VALUES
  ('text', 'google/gemini-4-neon'),
  ('text', 'google/gemini-helium'),
  ('text', 'google/gemini-3.5-flash-lite'),
  ('image', 'google/gemini-nano-banana-3'),
  ('image', 'google/gemini-nano-banana-2.1'),
  ('image', 'google/gemini-3.1-flash-lite-image'),
  ('video', 'google/veo-3.1'),
  ('video', 'google/veo-3.1-fast'),
  ('video', 'google/veo-3.1-lite');

-- No longer offered by OpenRouter.
DELETE FROM model_filters WHERE model_id = 'anthropic/claude-3.5-haiku';
