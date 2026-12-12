-- =====================================================================
-- Phase 9 · Activity 3 · Part A – capacity rules, ONE connection at a time
-- db/tests/system/03_capacity_sequential.sql      (akoma_verify only)
--
-- Sequential = each transaction finishes before the next one starts, so
-- nothing here can prove concurrency safety (that is Part B). These tests
-- prove the RULES: accept while places remain, refuse when full, a
-- cancellation frees a place, only 'booked' counts, capacity cannot drop
-- below bookings, unsafe isolation refused, booking/cancellation windows.
--
-- Unlike Activity 2 this script uses several transactions (needed for the
-- isolation-level and "after the class started" tests). Fixtures are
-- committed into the throw-away akoma_verify, which the runner drops.
-- Expected SQLSTATEs: AK001 full, AK002 window, AK003 immutable booking,
-- AK004 capacity below bookings, AK005 unsafe isolation (db/README.md §4).
-- =====================================================================
\set ON_ERROR_STOP 1
\ir _harness.sql

-- ---------------------------------------------------------------------
-- Fixtures (labelled "P9S ...")
-- ---------------------------------------------------------------------
DO $$
DECLARE v bigint;
BEGIN
    PERFORM akoma.set_actor_staff((SELECT staff_id FROM akoma.staff WHERE role = 'system'));
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9S Manager', 'manager') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('mgr', v);
    PERFORM akoma.set_actor_staff(v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9S Desk', 'front_desk')    RETURNING staff_id INTO v; PERFORM pg_temp.set_id('desk', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9S Trainer 1', 'general')  RETURNING staff_id INTO v; PERFORM pg_temp.set_id('t1', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9S Trainer 2', 'general')  RETURNING staff_id INTO v; PERFORM pg_temp.set_id('t2', v);
    INSERT INTO akoma.trainer (trainer_id) VALUES (pg_temp.id('t1')), (pg_temp.id('t2'));
    INSERT INTO akoma.class_type (name) VALUES ('P9S Type') RETURNING class_type_id INTO v; PERFORM pg_temp.set_id('type', v);
    FOR i IN 1..7 LOOP
        INSERT INTO akoma.member (full_name, email) VALUES ('P9S Member ' || i, 'p9s.m' || i || '@verify.test') RETURNING member_id INTO v;
        PERFORM pg_temp.set_id('m' || i, v);
        -- a plan from today: a new booking needs one (PLN-09, AK012 since 2026-12-12)
        INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
        VALUES (v, (SELECT plan_id FROM akoma.membership_plan WHERE plan_code = 'PAY_AS_YOU_GO'), current_date, pg_temp.id('mgr'));
    END LOOP;
    -- sA capacity 3 · sB capacity 2 · sC cancelled · sD already started · sE starts in 8 seconds · sF open, capacity 5
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('t1'), now() + interval '7 days', now() + interval '7 days 1 hour', 3, 'in_person', pg_temp.id('mgr'), pg_temp.room()) RETURNING session_id INTO v;
    PERFORM pg_temp.set_id('sA', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('t1'), now() + interval '8 days', now() + interval '8 days 1 hour', 2, 'in_person', pg_temp.id('mgr'), pg_temp.room()) RETURNING session_id INTO v;
    PERFORM pg_temp.set_id('sB', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('t1'), now() + interval '9 days', now() + interval '9 days 1 hour', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room()) RETURNING session_id INTO v;
    PERFORM pg_temp.set_id('sC', v);
    UPDATE akoma.class_session SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = pg_temp.id('mgr') WHERE session_id = v;
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('t2'), now() - interval '30 minutes', now() + interval '30 minutes', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room()) RETURNING session_id INTO v;
    PERFORM pg_temp.set_id('sD', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('t1'), clock_timestamp() + interval '8 seconds', clock_timestamp() + interval '1 hour', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room()) RETURNING session_id INTO v;
    PERFORM pg_temp.set_id('sE', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('t1'), now() + interval '10 days', now() + interval '10 days 1 hour', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room()) RETURNING session_id INTO v;
    PERFORM pg_temp.set_id('sF', v);   -- open session for the isolation-level tests
END $$;

-- Booking statement used throughout: front desk books member :m into session :s
CREATE OR REPLACE FUNCTION pg_temp.book_sql(p_member text, p_session text) RETURNS text LANGUAGE sql AS
$$ SELECT format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)',
                 pg_temp.id(p_member), pg_temp.id(p_session), pg_temp.id('desk')) $$;
CREATE OR REPLACE FUNCTION pg_temp.cancel_sql(p_member text, p_session text) RETURNS text LANGUAGE sql AS
$$ SELECT format($f$UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = %s
                    WHERE member_id = %s AND session_id = %s AND status = 'booked'$f$,
                 pg_temp.id('desk'), pg_temp.id(p_member), pg_temp.id(p_session)) $$;

-- =====================================================================
-- CAP-01..CAP-07  session sA, capacity 3
-- =====================================================================
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_eq('CAP-01a', 'VR-13', 'Start state of sA', pg_temp.fill(pg_temp.id('sA')), '0/3');
    PERFORM pg_temp.t_ok('CAP-01b', 'VR-13, FR-12', 'Booking accepted while places remain (1st of 3)', pg_temp.book_sql('m1', 'sA'), true);
    PERFORM pg_temp.t_ok('CAP-01c', 'VR-13, FR-12', 'Booking accepted while places remain (2nd of 3)', pg_temp.book_sql('m2', 'sA'), true);
    PERFORM pg_temp.t_ok('CAP-01d', 'VR-13, FR-12', 'Booking accepted for the LAST place (3rd of 3)',  pg_temp.book_sql('m3', 'sA'), true);
    PERFORM pg_temp.t_eq('CAP-01e', 'VR-13', 'sA is now exactly full', pg_temp.fill(pg_temp.id('sA')), '3/3');

    PERFORM pg_temp.t_err('CAP-02a', 'VR-14, BR-01', 'Booking when full refused', pg_temp.book_sql('m4', 'sA'), 'AK001');
    PERFORM pg_temp.t_eq('CAP-02b', 'VR-14', 'Refused booking left no row behind (rows for sA)',
        (SELECT count(*)::text FROM akoma.booking WHERE session_id = pg_temp.id('sA')), '3');
    PERFORM pg_temp.t_err('CAP-02c', 'VR-14, BR-01', 'Two bookings in ONE statement for the last place of a full session refused',
        format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s), (%s, %s, %s)',
               pg_temp.id('m4'), pg_temp.id('sA'), pg_temp.id('desk'), pg_temp.id('m5'), pg_temp.id('sA'), pg_temp.id('desk')), 'AK001');

    PERFORM pg_temp.t_ok('CAP-03a', 'VR-15, FR-14', 'Cancellation before the class is accepted', pg_temp.cancel_sql('m2', 'sA'), true);
    PERFORM pg_temp.t_eq('CAP-03b', 'VR-15', 'Cancellation freed one place', pg_temp.fill(pg_temp.id('sA')), '2/3');
    PERFORM pg_temp.t_ok('CAP-03c', 'VR-15', 'Freed place can be booked by another member', pg_temp.book_sql('m4', 'sA'), true);
    PERFORM pg_temp.t_eq('CAP-03d', 'VR-15', 'Full again', pg_temp.fill(pg_temp.id('sA')), '3/3');
    PERFORM pg_temp.t_err('CAP-03e', 'VR-15, CAP-07', 'Cancelled booking cannot be revived (would bypass the count)',
        format($f$UPDATE akoma.booking SET status = 'booked', cancelled_at = NULL, cancelled_by_staff_id = NULL
                  WHERE member_id = %s AND session_id = %s AND status = 'cancelled'$f$, pg_temp.id('m2'), pg_temp.id('sA')), 'AK003');
    PERFORM pg_temp.t_err('CAP-03f', 'VR-15, BKG-06', 'Booking cannot be moved into another session (would bypass that session''s count)',
        format('UPDATE akoma.booking SET session_id = %s WHERE member_id = %s AND session_id = %s AND status = ''booked''',
               pg_temp.id('sB'), pg_temp.id('m1'), pg_temp.id('sA')), 'AK003');
    PERFORM pg_temp.t_err('CAP-03g', 'VR-14', 'Still refused after cancel + rebook (no off-by-one)', pg_temp.book_sql('m5', 'sA'), 'AK001');

    -- CAP-04: what is counted. sA now has 4 rows: 3 booked + 1 cancelled.
    PERFORM pg_temp.t_eq('CAP-04a', 'VR-16, CAP-02', 'Rows for sA: booked / cancelled',
        (SELECT count(*) FILTER (WHERE status = 'booked') || ' booked / ' || count(*) FILTER (WHERE status = 'cancelled') || ' cancelled'
           FROM akoma.booking WHERE session_id = pg_temp.id('sA')), '3 booked / 1 cancelled');
    PERFORM pg_temp.t_eq('CAP-04b', 'VR-16, FR-19', 'Q1-style occupancy (LEFT JOIN, status filter in ON) counts only booked',
        (SELECT round(100.0 * count(b.booking_id) / s.capacity, 1)::text
           FROM akoma.class_session s LEFT JOIN akoma.booking b ON b.session_id = s.session_id AND b.status = 'booked'
          WHERE s.session_id = pg_temp.id('sA') GROUP BY s.capacity), '100.0');
END $$;

-- =====================================================================
-- CAP-05  Lowering capacity (CAP-06), session sB capacity 2
-- =====================================================================
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    PERFORM pg_temp.t_ok('CAP-05a', 'VR-18', 'Setup: book 2 of 2 in sB',
        pg_temp.book_sql('m1', 'sB') || '; ' || pg_temp.book_sql('m2', 'sB'), true);
    PERFORM pg_temp.t_err('CAP-05b', 'VR-18, CAP-06', 'Lower capacity 2 -> 1 below 2 active bookings refused',
        format('UPDATE akoma.class_session SET capacity = 1 WHERE session_id = %s', pg_temp.id('sB')), 'AK004');
    PERFORM pg_temp.t_ok('CAP-05c', 'VR-18', 'Raise capacity 2 -> 3 accepted',
        format('UPDATE akoma.class_session SET capacity = 3 WHERE session_id = %s', pg_temp.id('sB')), true);
    PERFORM pg_temp.t_ok('CAP-05d', 'VR-18', 'Lower capacity 3 -> 2, equal to active bookings, accepted',
        format('UPDATE akoma.class_session SET capacity = 2 WHERE session_id = %s', pg_temp.id('sB')), true);
    PERFORM pg_temp.t_eq('CAP-05e', 'VR-18', 'sB after the changes', pg_temp.fill(pg_temp.id('sB')), '2/2');
    PERFORM pg_temp.t_ok('CAP-05f', 'VR-18', 'Cancelled bookings do not block lowering: cancel 1, then lower 2 -> 1',
        pg_temp.cancel_sql('m2', 'sB') || '; ' || format('UPDATE akoma.class_session SET capacity = 1 WHERE session_id = %s', pg_temp.id('sB')), false);
END $$;

-- =====================================================================
-- CAP-06  Booking window (AMB-36)
-- =====================================================================
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_err('CAP-06a', 'VR-20, AMB-36', 'Booking a CANCELLED session refused', pg_temp.book_sql('m1', 'sC'), 'AK002');
    PERFORM pg_temp.t_err('CAP-06b', 'VR-20, AMB-36', 'Booking a session that has already STARTED refused', pg_temp.book_sql('m1', 'sD'), 'AK002');
    PERFORM pg_temp.t_ok ('CAP-06c', 'VR-20', 'Booking sE (starts in a few seconds) accepted while it has not started', pg_temp.book_sql('m6', 'sE'), true);
END $$;
\echo 'Waiting 9 s so that session sE starts (real clock, separate transactions) ...'
SELECT pg_sleep(9) \gset
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_err('CAP-06d', 'VR-20, AMB-22', 'Cancelling AFTER the class started refused (place cannot be "freed" retroactively)',
        pg_temp.cancel_sql('m6', 'sE'), 'AK002');
    PERFORM pg_temp.t_err('CAP-06e', 'VR-20, AMB-36', 'Booking sE after it started refused', pg_temp.book_sql('m7', 'sE'), 'AK002');
END $$;

-- =====================================================================
-- CAP-07  Isolation levels (AK005). Each needs its own transaction.
-- The outcome is written to p9_result inside the same transaction, which
-- then COMMITs (the statement under test failed or was undone).
-- =====================================================================
BEGIN ISOLATION LEVEL REPEATABLE READ;
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_err('CAP-07a', 'VR-19', 'Booking under REPEATABLE READ refused (its snapshot would miss a concurrent booking)',
        pg_temp.book_sql('m7', 'sF'), 'AK005');
    PERFORM pg_temp.t_err('CAP-07b', 'VR-19', 'Lowering capacity under REPEATABLE READ refused',
        format('UPDATE akoma.class_session SET capacity = 2 WHERE session_id = %s', pg_temp.id('sA')), 'AK005');
END $$;
COMMIT;
BEGIN ISOLATION LEVEL SERIALIZABLE;
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_ok('CAP-07c', 'VR-19', 'Booking under SERIALIZABLE allowed (sequential case)', pg_temp.book_sql('m7', 'sF'), false);
END $$;
COMMIT;

-- =====================================================================
-- CAP-08  Invariant over the WHOLE database (seed + fixtures)
-- =====================================================================
DO $$ BEGIN
    PERFORM pg_temp.t_eq('CAP-08a', 'VR-14, BR-01', 'Sessions anywhere with active bookings > capacity',
        (SELECT count(*)::text FROM akoma.class_session s
          WHERE (SELECT count(*) FROM akoma.booking b WHERE b.session_id = s.session_id AND b.status = 'booked') > s.capacity), '0');
END $$;

\ir _report.sql
