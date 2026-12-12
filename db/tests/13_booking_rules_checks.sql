-- =====================================================================
-- 13_booking_rules_checks.sql - NON-DESTRUCTIVE (ends with ROLLBACK).
-- Single-connection checks of the Activity 4 triggers. The two-connection
-- race for the last place is tested separately (13_concurrency_*.sql).
-- Sessions are placed relative to now() so the test stays valid any day.
-- =====================================================================
\ir _room_helper.sql
BEGIN;

DO $$
DECLARE
    v_desk bigint; v_sys bigint; v_tr bigint; v_tr2 bigint; v_type bigint;
    v_future bigint; v_roomy bigint; v_started bigint; v_cancelled bigint; v_past bigint;
    v_a bigint; v_b bigint; v_c bigint;
    v_bk_a bigint; v_bk bigint; v_bk_legacy bigint;
    v_at timestamptz;
BEGIN
    -- Reuse the system row if the seed has already created one (only one allowed).
    SELECT staff_id INTO v_sys FROM akoma.staff WHERE role = 'system';
    IF v_sys IS NULL THEN
        INSERT INTO akoma.staff (full_name, role) VALUES ('Legacy import', 'system') RETURNING staff_id INTO v_sys;
    END IF;
    -- Since Activity 5 every change needs an actor (AUD-08).
    PERFORM akoma.set_actor_staff(v_sys);
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Desk', 'front_desk') RETURNING staff_id INTO v_desk;
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Trainer', 'general') RETURNING staff_id INTO v_tr;
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Trainer 2', 'general') RETURNING staff_id INTO v_tr2;
    INSERT INTO akoma.trainer (trainer_id) VALUES (v_tr), (v_tr2);
    INSERT INTO akoma.class_type (name) VALUES ('Test Strength') RETURNING class_type_id INTO v_type;

    -- v_future: tomorrow, capacity 2      v_roomy: in 3 days, capacity 5 (trainer 2)
    -- v_started: began 30 min ago          v_cancelled: cancelled by the studio
    -- v_past: 20 days ago, capacity 1 (for the legacy import)
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, v_tr, now() + interval '1 day', now() + interval '1 day 1 hour', 2, 'in_person', v_desk, pg_temp.room()) RETURNING session_id INTO v_future;
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, v_tr2, now() + interval '3 days', now() + interval '3 days 1 hour', 5, 'in_person', v_desk, pg_temp.room()) RETURNING session_id INTO v_roomy;
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, v_tr, now() - interval '30 minutes', now() + interval '30 minutes', 8, 'in_person', v_desk, pg_temp.room()) RETURNING session_id INTO v_started;
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, status, cancelled_at, cancelled_by_staff_id, room_id)
    VALUES (v_type, v_tr, now() + interval '2 days', now() + interval '2 days 1 hour', 8, 'in_person', v_desk, 'cancelled', now(), v_desk, pg_temp.room()) RETURNING session_id INTO v_cancelled;
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, v_tr, now() - interval '20 days', now() - interval '20 days' + interval '1 hour', 1, 'in_person', v_desk, pg_temp.room()) RETURNING session_id INTO v_past;

    INSERT INTO akoma.member (full_name, email) VALUES ('Test A', 'test.a@example.com') RETURNING member_id INTO v_a;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test B', 'test.b@example.com') RETURNING member_id INTO v_b;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test C', 'test.c@example.com') RETURNING member_id INTO v_c;
    -- 2026-12-12 (PLN-09 now a database rule, AK012): members who book need a plan on the booking day.
    INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('TEST_BR_PLAN', 'Test booking-rules plan', 'per class');
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
    SELECT m, (SELECT plan_id FROM akoma.membership_plan WHERE plan_code = 'TEST_BR_PLAN'), current_date, v_desk
    FROM unnest(ARRAY[v_a, v_b, v_c]) AS m;

    -- R1 capacity: 2 places, 2 bookings accepted, the 3rd refused  (closes GAP1)
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_a, v_future, v_desk) RETURNING booking_id INTO v_bk_a;
    INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id) VALUES (v_b, v_future, v_b);
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_c, v_future, v_desk);
        RAISE EXCEPTION 'FAIL R1: third booking accepted into capacity 2';
    EXCEPTION WHEN SQLSTATE 'AK001' THEN RAISE NOTICE 'PASS R1: %', SQLERRM; END;

    -- R2 cancelling frees the place; C can now book
    UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now(), cancelled_by_member_id = v_a WHERE booking_id = v_bk_a;
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_c, v_future, v_desk) RETURNING booking_id INTO v_bk;
    RAISE NOTICE 'PASS R2: cancellation freed a place; booking % for C accepted', v_bk;

    -- R3 a cancelled booking cannot be revived  (closes GAP2)
    BEGIN
        UPDATE akoma.booking SET status = 'booked', cancelled_at = NULL, cancelled_by_member_id = NULL WHERE booking_id = v_bk_a;
        RAISE EXCEPTION 'FAIL R3: cancelled booking revived';
    EXCEPTION WHEN SQLSTATE 'AK003' THEN RAISE NOTICE 'PASS R3: %', SQLERRM; END;

    -- R4 a booking cannot be moved to another session
    BEGIN
        UPDATE akoma.booking SET session_id = v_roomy WHERE booking_id = v_bk;
        RAISE EXCEPTION 'FAIL R4: booking moved';
    EXCEPTION WHEN SQLSTATE 'AK003' THEN RAISE NOTICE 'PASS R4: %', SQLERRM; END;

    -- R5 booking time cannot be edited afterwards
    BEGIN
        UPDATE akoma.booking SET booked_at = booked_at - interval '1 day' WHERE booking_id = v_bk;
        RAISE EXCEPTION 'FAIL R5: booked_at edited';
    EXCEPTION WHEN SQLSTATE 'AK003' THEN RAISE NOTICE 'PASS R5: %', SQLERRM; END;

    -- R6 booking time is stamped by the database: a back-dated value is replaced
    INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id, booked_at)
    VALUES (v_a, v_roomy, v_a, '2020-01-01 00:00+00') RETURNING booked_at INTO v_at;
    IF v_at <> now() THEN RAISE EXCEPTION 'FAIL R6: booked_at = %', v_at; END IF;
    RAISE NOTICE 'PASS R6: client sent 2020-01-01, database stored %', v_at;

    -- R7 booking a cancelled session refused
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_a, v_cancelled, v_desk);
        RAISE EXCEPTION 'FAIL R7';
    EXCEPTION WHEN SQLSTATE 'AK002' THEN RAISE NOTICE 'PASS R7: %', SQLERRM; END;

    -- R8 booking a session that has started refused
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_a, v_started, v_desk);
        RAISE EXCEPTION 'FAIL R8';
    EXCEPTION WHEN SQLSTATE 'AK002' THEN RAISE NOTICE 'PASS R8: %', SQLERRM; END;

    -- R9 the legacy import may record a PAST booking, keeping its original time ...
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, booked_at, legacy_booking_id)
    VALUES (v_a, v_past, v_sys, now() - interval '20 days', 99001) RETURNING booking_id INTO v_bk_legacy;
    RAISE NOTICE 'PASS R9a: legacy booking % into a past session accepted', v_bk_legacy;
    --    ... but NOT past capacity (this is booking 94's situation)
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, booked_at, legacy_booking_id)
        VALUES (v_b, v_past, v_sys, now() - interval '20 days', 99002);
        RAISE EXCEPTION 'FAIL R9b: legacy import overfilled a session';
    EXCEPTION WHEN SQLSTATE 'AK001' THEN RAISE NOTICE 'PASS R9b: %', SQLERRM; END;
    --    ... and an ordinary member/staff still cannot book that past session
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_c, v_past, v_desk);
        RAISE EXCEPTION 'FAIL R9c';
    EXCEPTION WHEN SQLSTATE 'AK002' THEN RAISE NOTICE 'PASS R9c: %', SQLERRM; END;

    -- R10 cancelling after the session started refused (AMB-22)
    BEGIN
        UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = v_desk
        WHERE booking_id = v_bk_legacy;
        RAISE EXCEPTION 'FAIL R10';
    EXCEPTION WHEN SQLSTATE 'AK002' THEN RAISE NOTICE 'PASS R10: %', SQLERRM; END;

    -- R11 capacity: v_future has 2 active (B, C). Lower to 1 refused; to 2 ok; raise ok
    BEGIN
        UPDATE akoma.class_session SET capacity = 1 WHERE session_id = v_future;
        RAISE EXCEPTION 'FAIL R11a';
    EXCEPTION WHEN SQLSTATE 'AK004' THEN RAISE NOTICE 'PASS R11a: %', SQLERRM; END;
    UPDATE akoma.class_session SET capacity = 2 WHERE session_id = v_future;
    UPDATE akoma.class_session SET capacity = 3 WHERE session_id = v_future;
    RAISE NOTICE 'PASS R11b: capacity kept at 2 and raised to 3 accepted';
END
$$;

-- R12 REPEATABLE READ refused for bookings (separate transaction: the
-- isolation level must be set before the first statement).
ROLLBACK;
BEGIN ISOLATION LEVEL REPEATABLE READ;
DO $$
BEGIN
    PERFORM akoma.assert_safe_isolation();
    RAISE EXCEPTION 'FAIL R12: REPEATABLE READ accepted';
EXCEPTION WHEN SQLSTATE 'AK005' THEN RAISE NOTICE 'PASS R12: %', SQLERRM;
END
$$;
ROLLBACK;

-- Evidence: triggers installed
SELECT event_object_table AS table_name, trigger_name, action_timing, string_agg(event_manipulation, ', ') AS events
FROM   information_schema.triggers
WHERE  trigger_schema = 'akoma'
GROUP  BY 1, 2, 3
ORDER  BY 1, 2;
