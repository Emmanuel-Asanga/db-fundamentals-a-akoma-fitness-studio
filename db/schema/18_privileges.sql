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

-- Reference data and operational data: read, add, change. History is never
-- deleted (members anonymised, bookings/sessions cancelled).
GRANT SELECT, INSERT, UPDATE ON
    akoma.member, akoma.membership_plan,
    akoma.membership_period, akoma.class_type, akoma.room, akoma.class_session, akoma.booking
TO akoma_app_role;

-- The one DELETE: a session created by mistake (scheduled, not started, never
-- booked). trg_class_session_delete_rules refuses every other session (AK009)
-- and the delete is audited (D-01).
GRANT DELETE ON akoma.class_session TO akoma_app_role;
-- The same for a member created by mistake (no booking, plan period, note or
-- recorded action). trg_member_delete_rules refuses every other member
-- (AK009); the delete is audited (AMB-47).
GRANT DELETE ON akoma.member TO akoma_app_role;

-- Staff and trainers: read only (D-03). The audit records WHO made a change
-- from akoma.set_actor_staff(id), which accepts any active staff id. If the
-- application could also create staff, it could invent an 'owner' and act as
-- it. Staff administration is therefore an admin task (akoma_admin), done
-- outside the application. Trust boundary that remains: the application is
-- trusted to name the real person behind each change (see DESIGN_RATIONALE).
GRANT SELECT ON akoma.staff, akoma.trainer TO akoma_app_role;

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
