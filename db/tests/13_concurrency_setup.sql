-- =====================================================================
-- 13_concurrency_setup.sql  -  COMMITS test fixtures (needed: the two racing
-- windows are separate connections and can only see COMMITTED rows).
-- Creates: 1 trainer, 1 class type, 1 session TOMORROW with capacity 1,
-- 2 members. All labelled "CONCURRENCY TEST" / @concurrency.test so the
-- cleanup script can find and remove exactly these rows afterwards.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir _room_helper.sql
-- STAGE NOTE: after Activity 5 (history + audit), test rows can no longer be
-- deleted from the real database, so this test refuses to run in "akoma".
-- Run it in the throw-away verification database instead (Activity 8).
DO $$
BEGIN
    IF current_database() = 'akoma'
       AND EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_audit_booking') THEN
        RAISE EXCEPTION 'Concurrency fixtures cannot be removed once history/audit rules are installed. Run this test in the verification database (Activity 8), not in akoma.';
    END IF;
END
$$;
BEGIN;
SELECT akoma.set_actor_staff(staff_id) FROM akoma.staff WHERE role = 'system';

WITH s AS (
    INSERT INTO akoma.staff (full_name, role) VALUES ('CONCURRENCY TEST trainer', 'general') RETURNING staff_id
)
INSERT INTO akoma.trainer (trainer_id) SELECT staff_id FROM s;

INSERT INTO akoma.class_type (name) VALUES ('CONCURRENCY TEST class');

INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
SELECT ct.class_type_id, st.staff_id, now() + interval '1 day', now() + interval '1 day 1 hour', 1, 'in_person', st.staff_id, pg_temp.room()
FROM   akoma.class_type ct, akoma.staff st
WHERE  ct.name = 'CONCURRENCY TEST class' AND st.full_name = 'CONCURRENCY TEST trainer';

INSERT INTO akoma.member (full_name, email) VALUES
    ('CONCURRENCY TEST member A', 'member.a@concurrency.test'),
    ('CONCURRENCY TEST member B', 'member.b@concurrency.test');

-- 2026-12-12 (PLN-09 now a database rule, AK012): both racers need a plan today.
INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
SELECT m.member_id, p.plan_id, current_date, st.staff_id
FROM   akoma.member m, akoma.membership_plan p, akoma.staff st
WHERE  m.email LIKE '%@concurrency.test' AND p.plan_code = 'PAY_AS_YOU_GO' AND st.full_name = 'CONCURRENCY TEST trainer';

COMMIT;

SELECT cs.session_id, cs.capacity, cs.starts_at,
       (SELECT count(*) FROM akoma.booking b WHERE b.session_id = cs.session_id AND b.status = 'booked') AS active_bookings
FROM   akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id)
WHERE  ct.name = 'CONCURRENCY TEST class';
