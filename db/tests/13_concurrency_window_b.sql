-- =====================================================================
-- 13_concurrency_window_b.sql  -  run in PowerShell window B, AFTER window A
-- shows "holds the LAST place". Expected: this INSERT waits until A commits,
-- then fails with "Session ... is full (1 of 1 places taken)", SQLSTATE AK001.
-- \timing shows how long it waited.
-- =====================================================================
\set ON_ERROR_STOP 0
\set VERBOSITY verbose
\timing on
BEGIN;
SELECT clock_timestamp() AS b_insert_started_at;

INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id)
SELECT m.member_id, cs.session_id, m.member_id
FROM   akoma.member m, akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id)
WHERE  m.email = 'member.b@concurrency.test' AND ct.name = 'CONCURRENCY TEST class'
RETURNING booking_id, member_id, session_id, status;

ROLLBACK;
SELECT clock_timestamp() AS b_finished_at;

\echo '>>> Final state of the test session (expected: capacity 1, active_bookings 1, member A only):'
SELECT cs.session_id, cs.capacity,
       count(b.booking_id) FILTER (WHERE b.status = 'booked') AS active_bookings,
       string_agg(m.full_name, ', ') FILTER (WHERE b.status = 'booked') AS booked_members
FROM   akoma.class_session cs
JOIN   akoma.class_type ct USING (class_type_id)
LEFT   JOIN akoma.booking b ON b.session_id = cs.session_id
LEFT   JOIN akoma.member  m ON m.member_id  = b.member_id
WHERE  ct.name = 'CONCURRENCY TEST class'
GROUP  BY cs.session_id, cs.capacity;
