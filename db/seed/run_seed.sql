-- =====================================================================
-- run_seed.sql - loads the sample data in ONE transaction.
-- Run from the REPOSITORY ROOT (the \copy paths are relative to it):
--
--   Dry run (default) - load, check, then ROLLBACK; nothing is kept:
--     psql -U postgres -d akoma -f db/seed/run_seed.sql
--   Commit for real:
--     psql -U postgres -d akoma -v commit=true -f db/seed/run_seed.sql
--   Also load the labelled TEST fixtures (empty session, never-booked member):
--     add  -v fixtures=true
--
-- Why one transaction: history rows can never be deleted afterwards, so a
-- half-finished or wrong load must never be committed. If ANY statement or
-- ANY check in 99_seed_checks.sql fails, psql stops and nothing is kept.
-- Running it twice fails at CREATE SCHEMA legacy (prevents a double load).
-- Must run as a database administrator (postgres): only an admin may act
-- as the "Legacy import" identity and record past bookings and prices.
-- =====================================================================
\set ON_ERROR_STOP 1
\if :{?commit}
\else
    \set commit false
\endif
\if :{?fixtures}
\else
    \set fixtures false
\endif
\echo 'commit   =' :commit
\echo 'fixtures =' :fixtures

BEGIN;
\ir 01_legacy_staging.sql
\ir 02_reference_data.sql
\ir 03_members_and_plan_history.sql
\ir 04_sessions.sql
\ir 05_bookings.sql
\ir 06_member_notes.sql
\if :fixtures
\ir 90_test_fixtures.sql
\endif
\ir 99_seed_checks.sql
\ir 99b_redact_legacy_personal_data.sql

\if :commit
COMMIT;
\echo '>>> SEED COMMITTED'
\else
ROLLBACK;
\echo '>>> DRY RUN ONLY: everything above was rolled back. Re-run with -v commit=true to keep it.'
\endif
