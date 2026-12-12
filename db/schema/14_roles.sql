-- =====================================================================
-- 14_roles.sql   (Activity 5)
-- Group roles (NOLOGIN: nobody logs in as these; real users are GRANTed them).
--   akoma_admin       migrations and the legacy import. Only a member of this
--                     role may act as the "system" (Legacy import) identity.
--                     A superuser (postgres) counts as a member automatically.
--   akoma_app_role    the Java application: read/insert/update; the only
--                     DELETE is a never-booked future session (D-01);
--                     staff/trainer read-only (D-03); audit log read-only;
--                     no access to member notes.
--   akoma_notes_role  staff allowed to read/write member notes (health data).
-- Roles belong to the whole PostgreSQL SERVER, not one database, so they are
-- created only if missing (re-running on the same server is safe).
-- Login users and passwords are NOT created here (no secrets in the repo):
-- see setup instructions.
-- =====================================================================
BEGIN;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'akoma_admin') THEN
        CREATE ROLE akoma_admin NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'akoma_app_role') THEN
        CREATE ROLE akoma_app_role NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'akoma_notes_role') THEN
        CREATE ROLE akoma_notes_role NOLOGIN;
    END IF;
END
$$;

COMMENT ON ROLE akoma_admin      IS 'Akoma: migrations and legacy import; may act as the system identity.';
COMMENT ON ROLE akoma_app_role   IS 'Akoma: Java application. DELETE only on unbooked future sessions and members with no history, staff read-only, audit read-only, no member notes.';
COMMENT ON ROLE akoma_notes_role IS 'Akoma: staff permitted to read/write member notes (health data).';

COMMIT;
