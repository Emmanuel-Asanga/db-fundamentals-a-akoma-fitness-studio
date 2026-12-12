-- =====================================================================
-- 99b_redact_legacy_personal_data.sql - runs AFTER the seed checks (D-04).
-- The raw CSV copy in legacy.class_bookings was needed to load and check
-- the data (C1-C11). Once that is done, its health notes and phone numbers
-- are blanked: health notes must live ONLY in akoma_private.member_note
-- (MODEL sec. 11), and phones only in akoma.member, where anonymisation
-- can reach them. The evidence is not lost: data/*.csv are kept unchanged
-- in the repository (SHA-256 in BASELINE_INVESTIGATION.md), and
-- legacy.booking_import_result still records what happened to every row.
-- Evaluation issue 9 (2026-12-12): member names and e-mail addresses are
-- blanked too (class_bookings.member_name / member_email and
-- plan_changes.member_email), so an erasure has nothing left to reach in
-- legacy. The independent query tests (05_queries_verdicts.sql, HIS-02i)
-- read data/*.csv directly instead. Kept: booking ids, class, trainer,
-- capacity, time, plans, and the staff name in changed_by.
-- =====================================================================
UPDATE legacy.class_bookings
   SET member_notes = NULL,
       member_phone = NULL,
       member_name  = NULL,
       member_email = NULL
 WHERE member_notes IS NOT NULL OR member_phone IS NOT NULL
    OR member_name IS NOT NULL OR member_email IS NOT NULL;

UPDATE legacy.plan_changes
   SET member_email = NULL
 WHERE member_email IS NOT NULL;

COMMENT ON COLUMN legacy.class_bookings.member_notes IS 'Blanked after import (D-04): notes live only in akoma_private.member_note.';
COMMENT ON COLUMN legacy.class_bookings.member_phone IS 'Blanked after import (D-04): phones live only in akoma.member.';
COMMENT ON COLUMN legacy.class_bookings.member_name  IS 'Blanked after import (issue 9): names live only in akoma.member.';
COMMENT ON COLUMN legacy.class_bookings.member_email IS 'Blanked after import (issue 9): e-mails live only in akoma.member.';
COMMENT ON COLUMN legacy.plan_changes.member_email   IS 'Blanked after import (issue 9): e-mails live only in akoma.member.';

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM legacy.class_bookings
                WHERE member_notes IS NOT NULL OR member_phone IS NOT NULL
                   OR member_name IS NOT NULL OR member_email IS NOT NULL)
    OR EXISTS (SELECT 1 FROM legacy.plan_changes WHERE member_email IS NOT NULL) THEN
        RAISE EXCEPTION 'FAIL C12: the legacy CSV copy still holds notes, phone numbers, names or e-mail addresses';
    END IF;
    RAISE NOTICE 'PASS C12: no health notes, phone numbers, member names or e-mail addresses left in the legacy CSV copy';
END
$$;
