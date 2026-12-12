-- =====================================================================
-- 99b_redact_legacy_personal_data.sql - runs AFTER the seed checks (D-04).
-- The raw CSV copy in legacy.class_bookings was needed to load and check
-- the data (C1-C11). Once that is done, its health notes and phone numbers
-- are blanked: health notes must live ONLY in akoma_private.member_note
-- (MODEL sec. 11), and phones only in akoma.member, where anonymisation
-- can reach them. The evidence is not lost: data/*.csv are kept unchanged
-- in the repository (SHA-256 in BASELINE_INVESTIGATION.md), and
-- legacy.booking_import_result still records what happened to every row.
-- =====================================================================
UPDATE legacy.class_bookings
   SET member_notes = NULL,
       member_phone = NULL
 WHERE member_notes IS NOT NULL OR member_phone IS NOT NULL;

COMMENT ON COLUMN legacy.class_bookings.member_notes IS 'Blanked after import (D-04): notes live only in akoma_private.member_note.';
COMMENT ON COLUMN legacy.class_bookings.member_phone IS 'Blanked after import (D-04): phones live only in akoma.member.';

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM legacy.class_bookings WHERE member_notes IS NOT NULL OR member_phone IS NOT NULL) THEN
        RAISE EXCEPTION 'FAIL C12: legacy.class_bookings still holds notes or phone numbers';
    END IF;
    RAISE NOTICE 'PASS C12: no health notes or phone numbers left in legacy.class_bookings';
END
$$;
