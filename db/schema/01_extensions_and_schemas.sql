-- =====================================================================
-- 01_extensions_and_schemas.sql
-- Akoma Fitness Studio - Phase 6, step 1 of the schema build.
-- Run while connected to the database "akoma".
-- Safe to read: creates objects only, changes and deletes nothing.
-- =====================================================================
BEGIN;

-- btree_gist lets one EXCLUDE constraint combine "same id" (=) with
-- "time ranges overlap" (&&). Needed for: no overlapping membership
-- periods per member (PLN-01) and no overlapping sessions per trainer (SCH-02).
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- Operational tables (members, plans, sessions, bookings, audit).
CREATE SCHEMA akoma;
COMMENT ON SCHEMA akoma IS
  'Akoma Fitness Studio operational data: members, staff, plans, sessions, bookings, audit log.';

-- Restricted schema for free-form member notes, which include health
-- information (MODEL.md sec. 11, NOTE-03). Access is granted separately.
CREATE SCHEMA akoma_private;
COMMENT ON SCHEMA akoma_private IS
  'Restricted: member notes (may contain health information). Access only for permitted roles.';

-- Show times in Ghana time by default (AMB-08, provisional). Values are
-- still stored as absolute instants (timestamptz); this only affects display
-- and how a time typed without a zone is interpreted. Applies to NEW connections.
-- Applied to whichever database this script runs in (akoma, akoma_verify, ...),
-- not a hard-coded name, so a verification copy never changes the real one.
DO $$
BEGIN
    EXECUTE format('ALTER DATABASE %I SET timezone TO %L', current_database(), 'Africa/Accra');
END
$$;

COMMIT;
