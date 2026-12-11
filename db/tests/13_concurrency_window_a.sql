-- =====================================================================
-- 13_concurrency_window_a.sql  -  run in PowerShell window A FIRST.
-- Takes the last place but does NOT commit until you press Enter.
-- =====================================================================
\set ON_ERROR_STOP 1
\timing on
BEGIN;

INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id)
SELECT m.member_id, cs.session_id, m.member_id
FROM   akoma.member m, akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id)
WHERE  m.email = 'member.a@concurrency.test' AND ct.name = 'CONCURRENCY TEST class'
RETURNING booking_id, member_id, session_id, status;

\echo ''
\echo '>>> WINDOW A holds the LAST place and has NOT committed.'
\echo '>>> Now start window B. Window B should HANG (it is waiting for the session lock).'
\echo '>>> Leave B hanging for a few seconds, then come back here.'
\prompt '>>> Press Enter to COMMIT window A ... ' go_a

COMMIT;
\echo '>>> WINDOW A committed. Look at window B now.'
