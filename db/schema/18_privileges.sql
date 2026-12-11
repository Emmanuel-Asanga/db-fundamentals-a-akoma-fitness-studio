-- =====================================================================
-- 18_privileges.sql   (Activity 5)
-- Least privilege. The triggers stop mistakes by anyone; privileges stop a
-- role from even attempting what it should never do.
-- =====================================================================
BEGIN;

-- Nobody gets anything by default.
REVOKE ALL ON SCHEMA akoma, akoma_private FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA akoma, akoma_private FROM PUBLIC;

-- ---------------- application ----------------
GRANT USAGE ON SCHEMA akoma TO akoma_app_role;

-- Reference data and operational data: read, add, change. No DELETE anywhere:
-- history is never deleted (members anonymised, bookings/sessions cancelled).
GRANT SELECT, INSERT, UPDATE ON
    akoma.staff, akoma.trainer, akoma.member, akoma.membership_plan,
    akoma.membership_period, akoma.class_type, akoma.class_session, akoma.booking
TO akoma_app_role;

-- Prices are only ever added (a new row), never updated.
GRANT SELECT, INSERT ON akoma.plan_price TO akoma_app_role;

-- Audit log: read only (investigating disputes). Rows are written by the
-- SECURITY DEFINER audit trigger, never directly.
GRANT SELECT ON akoma.audit_log TO akoma_app_role;

-- ---------------- member notes (health data) ----------------
GRANT USAGE ON SCHEMA akoma, akoma_private TO akoma_notes_role;
GRANT SELECT ON akoma.staff, akoma.member TO akoma_notes_role;      -- set_actor_* and joins
GRANT SELECT, INSERT, DELETE ON akoma_private.member_note TO akoma_notes_role;  -- DELETE = retention (NOTE-05)

COMMIT;
