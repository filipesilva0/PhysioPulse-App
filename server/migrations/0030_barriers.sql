-- 10 Dec 2026: remove the editing barriers found in the audit (claude/BARRIERS.md).

-- ── Plans ────────────────────────────────────────────────────────────────────────────────────────
-- "Por sessão": a plan that charges a fixed price for each visit (owner: "a plan of 30€ a session, not monthly,
-- not one time"). `applies_to` says which visits it prices: one kind, or 'all'.
-- Packages and monthly plans can now be for home visits too ('home').
ALTER TABLE patient_plans DROP CONSTRAINT IF EXISTS patient_plans_kind_check;
ALTER TABLE patient_plans ADD CONSTRAINT patient_plans_kind_check CHECK (kind IN ('pack', 'monthly', 'per_visit'));
ALTER TABLE patient_plans DROP CONSTRAINT IF EXISTS patient_plans_applies_to_check;
ALTER TABLE patient_plans ADD CONSTRAINT patient_plans_applies_to_check
    CHECK (applies_to IN ('session', 'class', 'home', 'assessment', 'all'));
ALTER TABLE products DROP CONSTRAINT IF EXISTS products_applies_to_check;
ALTER TABLE products ADD CONSTRAINT products_applies_to_check CHECK (applies_to IN ('session', 'class', 'home'));
-- What the owner forgave of a package's price ("Perdoar o resto"): no longer owed.
ALTER TABLE patient_plans ADD COLUMN waived_cents INT NOT NULL DEFAULT 0 CHECK (waived_cents >= 0);

-- The per-patient prices of 0.25.0 become "Por sessão" plans, so there's one place to see and change how someone pays.
INSERT INTO patient_plans (id, patient_id, product_id, kind, applies_to, name_pt, name_en, price_cents, sessions, instalments,
                           starts_on, status, note, vat_exempt)
SELECT gen_random_uuid(), p.id, NULL, 'per_visit', pr.visit_kind, 'Por sessão', 'Per session', pr.price_cents, NULL, 1,
       COALESCE(p.created_at::date, CURRENT_DATE), 'active', '', pr.vat_exempt
FROM patients p JOIN products pr ON pr.id = p.price_product_id AND pr.kind = 'visit'
WHERE p.deleted_at IS NULL;
UPDATE patients SET price_product_id = NULL WHERE price_product_id IS NOT NULL;

-- ── Payments ─────────────────────────────────────────────────────────────────────────────────────
-- What a payment pays for can be corrected, even after the invoice (it doesn't change the invoice); who paid
-- can be corrected while there's no invoice.
CREATE OR REPLACE FUNCTION payments_guard() RETURNS trigger AS $$
DECLARE free TEXT[] := ARRAY['invoice_number', 'invoice_file_id', 'invoiced_at', 'note', 'voided_at', 'voided_by', 'void_reason',
                             'appointment_id', 'plan_id', 'covers_month', 'for_patient_id'];
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.invoice_number <> '' THEN RAISE EXCEPTION 'an invoiced payment can''t be deleted; void it'; END IF;
        IF month_is_closed(OLD.received_on) THEN RAISE EXCEPTION 'month closed'; END IF;
        RETURN OLD;
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF month_is_closed(NEW.received_on) THEN RAISE EXCEPTION 'month closed'; END IF;
        RETURN NEW;
    END IF;
    -- The appointment, plan or child it pointed to was deleted (ON DELETE SET NULL): always allowed.
    IF (to_jsonb(NEW) - 'appointment_id' - 'plan_id' - 'invoice_file_id' - 'for_patient_id') = (to_jsonb(OLD) - 'appointment_id' - 'plan_id' - 'invoice_file_id' - 'for_patient_id')
       AND (NEW.appointment_id IS NULL OR NEW.appointment_id = OLD.appointment_id)
       AND (NEW.plan_id IS NULL OR NEW.plan_id = OLD.plan_id)
       AND (NEW.for_patient_id IS NULL OR NEW.for_patient_id = OLD.for_patient_id)
       AND (NEW.invoice_file_id IS NULL OR NEW.invoice_file_id IS NOT DISTINCT FROM OLD.invoice_file_id) THEN
        RETURN NEW;
    END IF;
    IF month_is_closed(OLD.received_on) OR month_is_closed(NEW.received_on) THEN RAISE EXCEPTION 'month closed'; END IF;
    IF OLD.voided_at IS NOT NULL THEN
        IF NEW.voided_at IS NULL AND (to_jsonb(NEW) - 'voided_at' - 'voided_by' - 'void_reason') = (to_jsonb(OLD) - 'voided_at' - 'voided_by' - 'void_reason') THEN
            RETURN NEW;
        END IF;
        RAISE EXCEPTION 'voided payment';
    END IF;
    IF OLD.invoice_number = '' THEN
        free := free || ARRAY['received_on', 'amount_cents', 'method', 'description', 'patient_id'];
    END IF;
    IF (to_jsonb(NEW) - free) IS DISTINCT FROM (to_jsonb(OLD) - free) THEN
        RAISE EXCEPTION 'an invoiced payment can''t be changed; void it and record it again';
    END IF;
    RETURN NEW;
END; $$ LANGUAGE plpgsql;

-- ── Patients ─────────────────────────────────────────────────────────────────────────────────────
-- "Dar alta" without a letter, "Reativar", and the date shown as "Com alta desde …".
ALTER TABLE patients ADD COLUMN discharged_on DATE;
UPDATE patients SET discharged_on = COALESCE(updated_at::date, CURRENT_DATE) WHERE NOT active AND discharged_on IS NULL;
-- Seen at home: new bookings start as a home visit at their address.
ALTER TABLE patients ADD COLUMN seen_at_home BOOLEAN NOT NULL DEFAULT FALSE;

-- ── Prescriptions ────────────────────────────────────────────────────────────────────────────────
-- "Dar por terminada": a prescription that won't be used any more stops counting and warning.
ALTER TABLE prescriptions ADD COLUMN ended_on DATE;

-- ── Notes ────────────────────────────────────────────────────────────────────────────────────────
-- A correction (retificação) to a signed note: a new signed note that points at the one it corrects.
ALTER TABLE notes ADD COLUMN amends_id UUID REFERENCES notes(id) ON DELETE SET NULL;

-- ── A tratar ─────────────────────────────────────────────────────────────────────────────────────
-- Each person can put an item off ("Adiar") or hide it ("Ignorar", until = NULL). The key names the item.
CREATE TABLE attention_snoozes (
    staff_id  UUID NOT NULL REFERENCES staff(id) ON DELETE CASCADE,
    key       TEXT NOT NULL CHECK (length(key) BETWEEN 1 AND 200),
    until     DATE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (staff_id, key)
);
