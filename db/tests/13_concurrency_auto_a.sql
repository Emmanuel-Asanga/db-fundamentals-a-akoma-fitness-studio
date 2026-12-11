-- =====================================================================
-- 13_concurrency_auto_a.sql - connection A for the automated race test.
-- Takes the last place, holds it UNCOMMITTED for 8 seconds, then commits.
-- Started in the background by run_concurrency_test.ps1.
-- =====================================================================
\set ON_ERROR_STOP 1
\timing on
BEGIN;

INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id)
SELECT m.member_id, cs.session_id, m.member_id
FROM   akoma.member m, akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id)
WHERE  m.email = 'member.a@concurrency.test' AND ct.name = 'CONCURRENCY TEST class'
RETURNING booking_id, member_id, session_id, status, clock_timestamp() AS a_inserted_at;

\echo '>>> A: holding the LAST place uncommitted for 8 seconds ...'
SELECT pg_sleep(8);
SELECT clock_timestamp() AS a_committing_at;
COMMIT;
\echo '>>> A: committed.'
