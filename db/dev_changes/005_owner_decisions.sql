-- =====================================================================
-- 005_owner_decisions.sql  (one-off, for databases built before it)
-- Phase 9 owner decisions 2026-12-12:
--   E-06   member and staff names are at most 200 characters
--   DB-10d prices keep numeric(10,2): extra decimals are rounded half-up
--          (no schema change - documented in db/schema/06_plan_price.sql)
-- A fresh build does NOT need this: 02_staff.sql and 04_member.sql already
-- hold the same constraints (same names and definitions).
-- Adding a CHECK validates every existing row first: if any name is longer
-- than 200 characters the whole script stops and nothing changes.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/005_owner_decisions.sql
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'ck_member_full_name_length') THEN
        RAISE EXCEPTION '005_owner_decisions.sql has already been applied to database %', current_database();
    END IF;
END
$guard$;

ALTER TABLE akoma.member ADD CONSTRAINT ck_member_full_name_length CHECK (char_length(full_name) <= 200);
ALTER TABLE akoma.staff  ADD CONSTRAINT ck_staff_full_name_length  CHECK (char_length(full_name) <= 200);

COMMIT;
