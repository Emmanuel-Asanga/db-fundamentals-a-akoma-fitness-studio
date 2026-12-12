-- =====================================================================
-- 013_redact_legacy_names_emails.sql  (one-off, for databases seeded before it)
-- Evaluation issue 9 (2026-12-12): the admin-only raw CSV copy kept every
-- original member's name and e-mail address (legacy.class_bookings) and
-- e-mail address (legacy.plan_changes), so an erasure could not reach them.
-- The fix: blank those columns, as db/seed/99b_redact_legacy_personal_data.sql
-- now does after the seed checks (it already blanked notes and phones, D-04).
-- Kept: booking ids, class, trainer, capacity, time, plans, the staff name in
-- changed_by, and legacy.booking_import_result. The independent query tests
-- (05_queries_verdicts.sql, HIS-02i) now read data/*.csv instead.
-- NOT removed by this script: the lab's input files data/*.csv in the
-- repository hold the same names and e-mail addresses.
-- A fresh build does NOT need this: the seed already does it. No table,
-- column, constraint or privilege changes (08_fingerprint.sql is unaffected);
-- only rows of the legacy schema and three column comments change.
-- Re-running is harmless: a second run finds nothing to blank (0 rows) and
-- is therefore not refused. Needs 012_audit_session_login.sql first.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/013_redact_legacy_names_emails.sql
-- One transaction: if anything fails, nothing is changed.
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                   WHERE table_schema = 'akoma' AND table_name = 'audit_log' AND column_name = 'session_login') THEN
        RAISE EXCEPTION 'Apply db/dev_changes/012_audit_session_login.sql to database % first', current_database();
    END IF;
    IF to_regclass('legacy.class_bookings') IS NULL OR to_regclass('legacy.plan_changes') IS NULL THEN
        RAISE EXCEPTION 'Database % has no legacy CSV copy (not seeded): nothing to redact', current_database();
    END IF;
END
$guard$;

-- ---------------- as in db/seed/99b_redact_legacy_personal_data.sql ----------------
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

COMMENT ON COLUMN legacy.class_bookings.member_name  IS 'Blanked after import (issue 9): names live only in akoma.member.';
COMMENT ON COLUMN legacy.class_bookings.member_email IS 'Blanked after import (issue 9): e-mails live only in akoma.member.';
COMMENT ON COLUMN legacy.plan_changes.member_email   IS 'Blanked after import (issue 9): e-mails live only in akoma.member.';

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM legacy.class_bookings
                WHERE member_notes IS NOT NULL OR member_phone IS NOT NULL
                   OR member_name IS NOT NULL OR member_email IS NOT NULL)
    OR EXISTS (SELECT 1 FROM legacy.plan_changes WHERE member_email IS NOT NULL) THEN
        RAISE EXCEPTION 'the legacy CSV copy still holds notes, phone numbers, names or e-mail addresses';
    END IF;
END
$$;

COMMIT;
