-- PKCE verifier for OAuth flows that require it (TikTok).
ALTER TABLE oauth_states ADD COLUMN code_verifier TEXT;
