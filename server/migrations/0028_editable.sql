-- 8 Dec 2026, owner: "everything should be editable. i cant remove anything from finances, even if i duplicate
-- something by mistake", "i cant tell the app which session we are in when a package is selected".

-- Payments: one that has no invoice number yet can be corrected (date, amount, method, description) or deleted
-- (a duplicate). Once it carries an invoice from the certified invoicing software it is a fiscal record: only the
-- invoice details and the note change, and a mistake is voided. A void can be undone. Closed months stay locked.
CREATE OR REPLACE FUNCTION payments_guard() RETURNS trigger AS $$
DECLARE free TEXT[] := ARRAY['invoice_number', 'invoice_file_id', 'invoiced_at', 'note', 'voided_at', 'voided_by', 'void_reason'];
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
    -- The appointment, plan or child (0027) it pointed to was deleted (ON DELETE SET NULL): always allowed.
    IF (to_jsonb(NEW) - 'appointment_id' - 'plan_id' - 'invoice_file_id' - 'for_patient_id') = (to_jsonb(OLD) - 'appointment_id' - 'plan_id' - 'invoice_file_id' - 'for_patient_id')
       AND (NEW.appointment_id IS NULL OR NEW.appointment_id = OLD.appointment_id)
       AND (NEW.plan_id IS NULL OR NEW.plan_id = OLD.plan_id)
       AND (NEW.for_patient_id IS NULL OR NEW.for_patient_id = OLD.for_patient_id)
       AND (NEW.invoice_file_id IS NULL OR NEW.invoice_file_id IS NOT DISTINCT FROM OLD.invoice_file_id) THEN
        RETURN NEW;
    END IF;
    IF month_is_closed(OLD.received_on) OR month_is_closed(NEW.received_on) THEN RAISE EXCEPTION 'month closed'; END IF;
    IF OLD.voided_at IS NOT NULL THEN
        -- Undo a void: only the void fields go back.
        IF NEW.voided_at IS NULL AND (to_jsonb(NEW) - 'voided_at' - 'voided_by' - 'void_reason') = (to_jsonb(OLD) - 'voided_at' - 'voided_by' - 'void_reason') THEN
            RETURN NEW;
        END IF;
        RAISE EXCEPTION 'voided payment';
    END IF;
    IF OLD.invoice_number = '' THEN
        free := free || ARRAY['received_on', 'amount_cents', 'method', 'description'];
    END IF;
    IF (to_jsonb(NEW) - free) IS DISTINCT FROM (to_jsonb(OLD) - free) THEN
        RAISE EXCEPTION 'an invoiced payment can''t be changed; void it and record it again';
    END IF;
    RETURN NEW;
END; $$ LANGUAGE plpgsql;

-- Packages: sessions used before the package was added to the app (on paper, or sold before the patient's
-- file existed), so the next session counts as the right one ("sessão 4 de 10").
ALTER TABLE patient_plans ADD COLUMN prior_used INT NOT NULL DEFAULT 0 CHECK (prior_used >= 0);

-- Several prices for the same kind of appointment (a normal session, a reduced or institutional one…).
-- One of them is the usual price; a patient can be given another one ("Como paga").
ALTER TABLE products ADD COLUMN is_default BOOLEAN NOT NULL DEFAULT TRUE;
UPDATE products SET is_default = (kind = 'visit');
DROP INDEX IF EXISTS products_one_visit_price;
CREATE UNIQUE INDEX products_one_default_visit_price ON products (visit_kind) WHERE kind = 'visit' AND active AND is_default;
ALTER TABLE patients ADD COLUMN price_product_id UUID REFERENCES products(id) ON DELETE SET NULL;

-- Quick record on the iPhone: a recording can start before its patient is chosen, and is linked later.
ALTER TABLE recordings ALTER COLUMN patient_id DROP NOT NULL;
