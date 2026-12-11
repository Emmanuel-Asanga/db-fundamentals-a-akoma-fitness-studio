-- =====================================================================
-- 001_dev02_staff_general_role.sql  (one-off, already-built databases only)
-- DEV-02: allow staff.role = 'general'.
-- A fresh build does NOT need this: 02_staff.sql already contains the
-- final constraint. Run once on a database built before 2026-12-11 16:10.
--
-- What it does: replaces one CHECK constraint. No rows are changed or
-- deleted. Both statements run in one transaction, so the table is never
-- left without a role check: either both happen or neither does.
-- =====================================================================
BEGIN;

ALTER TABLE akoma.staff DROP CONSTRAINT ck_staff_role;
ALTER TABLE akoma.staff ADD CONSTRAINT ck_staff_role
    CHECK (role IN ('owner', 'manager', 'front_desk', 'general', 'system'));

COMMENT ON COLUMN akoma.staff.role IS 'Access role: owner | manager | front_desk | general (no office access) | system. Teaching is recorded in akoma.trainer, not here.';

COMMIT;
