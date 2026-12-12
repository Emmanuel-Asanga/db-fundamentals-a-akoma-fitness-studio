-- =====================================================================
-- 006_pre_submission_fixes.sql  (one-off, for databases built before it)
-- Pre-submission audit fixes (2026-12-12):
--   D-01  a class session created by MISTAKE (scheduled, not started, never
--         booked) may be deleted - audited; every other session is still
--         refused (AK009). The app role gets DELETE on class_session only.
--   D-03  the app role can no longer create or change staff/trainers
--         (it could otherwise invent an 'owner' and act as it)
--   D-04  health notes and phone numbers are blanked in the legacy CSV copy
--         (they live only in akoma_private.member_note / akoma.member)
-- A fresh build does NOT need this: db/schema/14, 16, 18 and
-- db/seed/99b_redact_legacy_personal_data.sql already contain the same code
-- (the function below is copied from 16_history_rules.sql unchanged).
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/006_pre_submission_fixes.sql
-- One transaction: if anything fails, nothing is changed. Refuses to run twice.
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
               WHERE n.nspname = 'akoma' AND p.proname = 'trg_class_session_delete_rules') THEN
        RAISE EXCEPTION '006_pre_submission_fixes.sql has already been applied to database %', current_database();
    END IF;
END
$guard$;

-- ---------------- D-01 (as in 16_history_rules.sql) ----------------
DROP TRIGGER trg_class_session_no_delete ON akoma.class_session;

-- ---------------- class_session: delete only a session created by mistake ----------------
-- A session becomes history the moment it is booked, starts, or is
-- cancelled: from then on it is cancelled, never deleted. Before that it is
-- only a schedule entry, and removing a mistaken entry loses nothing the
-- business needs (BQ1 counts sessions that HAPPENED in a month). The
-- DELETE itself is still audited (17_audit.sql: action 'delete', old row,
-- acting staff member), so "who removed it and when" stays answerable.
-- Concurrency: DELETE locks the session row, the same row a new booking
-- locks (13_booking_rules.sql), so a booking and a delete cannot pass each
-- other; fk_booking_session (RESTRICT) remains the last line of defence.
CREATE FUNCTION akoma.trg_class_session_delete_rules()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status <> 'scheduled' THEN
        RAISE EXCEPTION 'class_session rows are history and are never deleted: session % is cancelled', OLD.session_id
            USING ERRCODE = 'AK009';
    END IF;
    IF OLD.starts_at <= now() THEN
        RAISE EXCEPTION 'class_session rows are history and are never deleted: session % has already started; cancel it instead', OLD.session_id
            USING ERRCODE = 'AK009';
    END IF;
    IF EXISTS (SELECT 1 FROM akoma.booking WHERE session_id = OLD.session_id) THEN
        RAISE EXCEPTION 'class_session rows are history and are never deleted: session % has bookings (active or cancelled); cancel it instead', OLD.session_id
            USING ERRCODE = 'AK009';
    END IF;
    RETURN OLD;
END;
$$;

CREATE TRIGGER trg_class_session_delete_rules
    BEFORE DELETE ON akoma.class_session
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_class_session_delete_rules();

COMMENT ON FUNCTION akoma.trg_class_session_delete_rules() IS
    'D-01: only a scheduled, not yet started, never booked session may be deleted (AK009 otherwise). Audited.';

-- ---------------- D-01 and D-03 privileges (as in 18_privileges.sql) ----------------
REVOKE INSERT, UPDATE ON akoma.staff, akoma.trainer FROM akoma_app_role;
GRANT DELETE ON akoma.class_session TO akoma_app_role;
COMMENT ON ROLE akoma_app_role IS 'Akoma: Java application. DELETE only on unbooked future sessions, staff read-only, audit read-only, no member notes.';

-- ---------------- D-04 (as in db/seed/99b_redact_legacy_personal_data.sql) ----------------
DO $legacy$
BEGIN
    IF to_regclass('legacy.class_bookings') IS NOT NULL THEN
        UPDATE legacy.class_bookings SET member_notes = NULL, member_phone = NULL
         WHERE member_notes IS NOT NULL OR member_phone IS NOT NULL;
        COMMENT ON COLUMN legacy.class_bookings.member_notes IS 'Blanked after import (D-04): notes live only in akoma_private.member_note.';
        COMMENT ON COLUMN legacy.class_bookings.member_phone IS 'Blanked after import (D-04): phones live only in akoma.member.';
    END IF;
END
$legacy$;

COMMIT;
