-- 5 Dec 2026: the clinic AI is a llama.cpp (OpenAI-protocol) server, e.g. shared by Lotus, which may ask for a key.
-- Sealed with SECRET_KEY (secret.rs), like the two-step secrets; never returned to the app.
-- ai_assistant_model is no longer used (one server, one model); it stays so older servers can still start.
ALTER TABLE clinic ADD COLUMN ai_key text;
