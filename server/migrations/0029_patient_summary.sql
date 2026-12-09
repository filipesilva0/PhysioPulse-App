-- 8 Dec 2026, owner: the "up next" card on Hoje shows "a quick ai summary of who the person is and what she has … it
-- doesnt have to be generated all the time, you can make the app bundle that after a session note is done".
-- The app's own model writes it (two short sentences) after a note is signed, or when the card has none yet, and
-- keeps it here. A table of its own, not a column on patients, so it never travels with the patient row
-- (reception's reduced file, the website, exports): only clinical roles read it (routes/agent.rs summary_*).
CREATE TABLE patient_summaries (
    patient_id  UUID PRIMARY KEY REFERENCES patients(id) ON DELETE CASCADE,
    text        TEXT NOT NULL CHECK (length(text) BETWEEN 1 AND 600),
    -- The newest signed note when it was written: a newer note means it's out of date.
    note_id     UUID,
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_by  UUID REFERENCES staff(id)
);
