-- =====================================================================
-- verify/92_dev_changes_status.sql - READ ONLY, any database (meant for the real "akoma").
-- Says which of the change scripts db/dev_changes/008-014 a database already has, using the
-- same markers each script's own guard checks, and prints the command for each one missing.
-- Needs a seeded database (the 013 check reads the legacy schema).
-- BEGIN READ ONLY: PostgreSQL itself refuses any write in this transaction.
--   psql -U postgres -d akoma -X -f db/tests/verify/92_dev_changes_status.sql
-- Apply missing scripts in order (each refuses to run out of order), then run this again.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset footer off
BEGIN READ ONLY;

WITH marker(script, applied) AS (
    VALUES
    ('008_review_fixes.sql',            to_regclass('akoma.room') IS NOT NULL),
    ('009_trainer_race_lock.sql',       EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                                                 WHERE n.nspname = 'akoma' AND p.proname = 'trg_class_session_trainer_available'
                                                   AND p.prosrc LIKE '%pg_advisory_xact_lock_shared(2201%')),
    ('010_room_race_lock.sql',          EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                                                 WHERE n.nspname = 'akoma' AND p.proname = 'trg_class_session_room_available'
                                                   AND p.prosrc LIKE '%pg_advisory_xact_lock_shared(2202%')),
    ('011_anonymise_erases_notes.sql',  EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                                                 WHERE n.nspname = 'akoma' AND p.proname = 'trg_member_anonymise_erases_notes')),
    ('012_audit_session_login.sql',     EXISTS (SELECT 1 FROM information_schema.columns
                                                 WHERE table_schema = 'akoma' AND table_name = 'audit_log' AND column_name = 'session_login')),
    -- 013 changes rows, not structure: applied when the legacy copy holds no member name or e-mail
    ('013_redact_legacy_names_emails.sql',
        to_regclass('legacy.class_bookings') IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM legacy.class_bookings WHERE member_name IS NOT NULL OR member_email IS NOT NULL)
        AND NOT EXISTS (SELECT 1 FROM legacy.plan_changes WHERE member_email IS NOT NULL)),
    ('014_rooms_required_staff_login.sql', EXISTS (SELECT 1 FROM information_schema.columns
                                                 WHERE table_schema = 'akoma' AND table_name = 'staff' AND column_name = 'db_login'))
)
SELECT current_database() AS database, script,
       CASE WHEN applied THEN 'applied' ELSE 'MISSING' END AS status,
       CASE WHEN applied THEN ''
            ELSE 'psql -U postgres -d ' || current_database() || ' -v ON_ERROR_STOP=1 -f db/dev_changes/' || script END AS command_to_apply
  FROM marker
 ORDER BY script;

ROLLBACK;
