-- =====================================================================
-- Phase 8 - database state after the integration tests and the demo.
-- READ ONLY. Run as the Java login (proves its SELECT rights too):
--   psql -U akoma_java -d akoma -f evidence/verify_db_state.sql -o evidence/db_state.txt
-- Expected: seed untouched, NO leftover test rows, exactly the demo rows.
-- =====================================================================
\pset footer off
\echo '== V1 who is running this (must be akoma_java, read-only transaction)'
BEGIN READ ONLY;
SELECT current_user, current_setting('transaction_read_only') AS read_only;

\echo '== V2 totals (seed: 12 members, 21 sessions, 93 bookings; +1 member, +1 session per demo run)'
SELECT (SELECT count(*) FROM akoma.member)        AS members,
       (SELECT count(*) FROM akoma.class_session) AS sessions,
       (SELECT count(*) FROM akoma.booking)       AS bookings;

\echo '== V3 leftovers from the 48 rolled-back tests (all must be 0)'
SELECT (SELECT count(*) FROM akoma.member WHERE email LIKE 'it.%@akoma.test')              AS test_members,
       (SELECT count(*) FROM akoma.member WHERE full_name LIKE 'IT member%')               AS test_member_names,
       (SELECT count(*) FROM akoma.class_session WHERE starts_at > now() + interval '5 years') AS test_sessions_10y_ahead,
       (SELECT count(*) FROM akoma.audit_log a
         WHERE a.entity_name = 'member'
           AND NOT EXISTS (SELECT 1 FROM akoma.member m WHERE m.member_id = a.record_id))   AS audit_rows_for_missing_members;

\echo '== V4 seeded business data untouched (sessions before 2026, bookings unchanged)'
SELECT (SELECT count(*) FROM akoma.class_session WHERE starts_at < DATE '2026-01-01') AS seeded_sessions,
       (SELECT count(*) FROM akoma.booking)                                          AS bookings;

\echo '== V5 demo rows: members changed by a real staff member (not the legacy import), and all TEST FIXTURE sessions'
SELECT m.member_id, m.full_name, m.email, m.phone, m.status
FROM   akoma.member m
WHERE  m.member_id IN (SELECT record_id FROM akoma.audit_log
                       WHERE entity_name = 'member'
                         AND changed_by_staff_id IS DISTINCT FROM
                             (SELECT staff_id FROM akoma.staff WHERE role = 'system'))
ORDER  BY m.member_id;

SELECT s.session_id, s.class_type_id, s.trainer_id, s.starts_at, s.capacity, s.delivery_mode, s.status,
       s.cancelled_by_staff_id
FROM   akoma.class_session s
WHERE  s.class_type_id = (SELECT class_type_id FROM akoma.class_type WHERE name = 'TEST FIXTURE - empty session')
ORDER  BY s.session_id;

\echo '== V6 audit trail of changes by real staff (who and when)'
SELECT a.audit_id, a.entity_name, a.record_id, a.action, a.changed_by_staff_id, a.changed_at
FROM   akoma.audit_log a
WHERE  a.entity_name IN ('member', 'class_session')
  AND  a.changed_by_staff_id IS DISTINCT FROM (SELECT staff_id FROM akoma.staff WHERE role = 'system')
ORDER  BY a.audit_id;

\echo '== V7 least privilege: no member delete; session delete only through trg_class_session_delete_rules (D-01); staff read-only (D-03)'
SELECT has_table_privilege('akoma.member', 'DELETE')        AS can_delete_member,
       has_table_privilege('akoma.class_session', 'DELETE') AS can_delete_session,
       has_table_privilege('akoma.staff', 'INSERT')         AS can_create_staff;
ROLLBACK;
