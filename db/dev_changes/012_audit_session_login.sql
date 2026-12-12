-- =====================================================================
-- 012_audit_session_login.sql  (one-off, for databases built before it)
-- Evaluation issue 10 (2026-12-12): set_actor_staff() lets a session name
-- any active staff member as the actor, and the audit trail did not record
-- which DATABASE LOGIN made the change, so an entry could not be traced
-- back to a connection.
-- The fix: akoma.audit_log gets a column session_login, filled by its
-- default session_user. trg_audit (SECURITY DEFINER) does not list the
-- column, so the default applies; inside a SECURITY DEFINER function
-- current_user is the owner, but session_user stays the login that
-- connected (SET ROLE does not change it either). The application role
-- cannot insert into audit_log, so it cannot write another value.
-- Limit (DESIGN_RATIONALE 9.5): with one shared application login this
-- shows "the application" vs. "an admin in psql", not the person.
-- Tested by db/tests/system/15_privacy_fixes_tests.sql (AL-a ... AL-e).
-- A fresh build does NOT need this: db/schema/11_audit_log.sql already
-- declares the column with the same type, default and comment (checked by
-- db/tests/system/08_fingerprint.sql). The column is added WITHOUT a
-- default first, so rows written before this script stay NULL (unknown)
-- instead of being stamped with the login that ran the migration; the
-- default is set afterwards. audit_log is append-only: no row is changed.
-- Needs 011_anonymise_erases_notes.sql to have been applied first.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/012_audit_session_login.sql
-- One transaction: if anything fails, nothing is changed. Refuses to run twice.
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'akoma' AND p.proname = 'trg_member_anonymise_erases_notes') THEN
        RAISE EXCEPTION 'Apply db/dev_changes/011_anonymise_erases_notes.sql to database % first', current_database();
    END IF;
    IF EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_schema = 'akoma' AND table_name = 'audit_log' AND column_name = 'session_login') THEN
        RAISE EXCEPTION '012_audit_session_login.sql has already been applied to database %', current_database();
    END IF;
END
$guard$;

-- Existing rows keep NULL: the login that wrote them was never recorded.
ALTER TABLE akoma.audit_log ADD COLUMN session_login text;
ALTER TABLE akoma.audit_log ALTER COLUMN session_login SET DEFAULT session_user;

COMMENT ON COLUMN akoma.audit_log.session_login IS 'Database login (session_user) that made the change; NULL for rows written before 012.';

COMMIT;
