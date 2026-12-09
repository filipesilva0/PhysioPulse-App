-- 8 Dec 2026: the anamnesis redesign. The old columns stay as they are (nothing to move); the new parts are a
-- template (adult or child) and a flat JSON object of details (see src/anamnesis.rs for its keys).
ALTER TABLE anamnesis
    ADD COLUMN template TEXT NOT NULL DEFAULT 'adult' CHECK (template IN ('adult', 'child')),
    ADD COLUMN details  JSONB NOT NULL DEFAULT '{}' CHECK (jsonb_typeof(details) = 'object');
