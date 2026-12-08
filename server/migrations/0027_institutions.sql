-- 8 Dec 2026: some "patients" are institutions (a school, a care home, an association) that send several children.
-- An institution is a row in `patients` with kind = 'institution': it has a name, NIF, contacts and a contact person
-- (guardian_name / guardian_phone), buys packages and pays, but has no clinical record and can't be booked.
-- A child points at its institution; with bill_to_institution the child's sessions are owed by the institution
-- and can use the institution's packages. Clinical notes stay on each child's own file.
ALTER TABLE patients
    ADD COLUMN kind TEXT NOT NULL DEFAULT 'person' CHECK (kind IN ('person', 'institution')),
    ADD COLUMN institution_id UUID REFERENCES patients(id) ON DELETE SET NULL,
    ADD COLUMN bill_to_institution BOOLEAN NOT NULL DEFAULT TRUE,
    ADD CONSTRAINT patients_institution_person CHECK (institution_id IS NULL OR (kind = 'person' AND institution_id <> id));
CREATE INDEX patients_institution ON patients(institution_id);

-- A payment made by an institution for one child's session: patient_id is who paid (the institution),
-- for_patient_id is the child who had it.
ALTER TABLE payments ADD COLUMN for_patient_id UUID REFERENCES patients(id) ON DELETE SET NULL;

-- payments_guard (0003) with for_patient_id treated like appointment_id/plan_id: it may only be cleared, when the
-- child's file is deleted outright.
CREATE OR REPLACE FUNCTION payments_guard() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'payments are never deleted; void them';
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
    IF month_is_closed(OLD.received_on) THEN RAISE EXCEPTION 'month closed'; END IF;
    IF OLD.voided_at IS NOT NULL THEN RAISE EXCEPTION 'voided payment'; END IF;
    -- Only the invoice details, the note and voiding may change.
    IF (to_jsonb(NEW) - 'invoice_number' - 'invoice_file_id' - 'invoiced_at' - 'note' - 'voided_at' - 'voided_by' - 'void_reason')
       IS DISTINCT FROM
       (to_jsonb(OLD) - 'invoice_number' - 'invoice_file_id' - 'invoiced_at' - 'note' - 'voided_at' - 'voided_by' - 'void_reason') THEN
        RAISE EXCEPTION 'a payment can''t be changed; void it and record it again';
    END IF;
    RETURN NEW;
END; $$ LANGUAGE plpgsql;
