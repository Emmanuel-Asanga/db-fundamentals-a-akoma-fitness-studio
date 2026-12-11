-- =====================================================================
-- 10_booking_checks.sql - NON-DESTRUCTIVE (ends with ROLLBACK).
-- Also shows, honestly, the rules NOT yet enforced (marked GAP), which
-- Activity 4 must close.
-- STAGE NOTE: written for the schema BEFORE 13_booking_rules.sql. After that
-- script, its sessions are in the past and GAP1/GAP2 are refused, so it stops
-- early by design. Kept as evidence of the pre-trigger state (see notes sec. 3).
-- =====================================================================
BEGIN;

DO $$
DECLARE
    v_desk  bigint; v_tr bigint; v_type bigint; v_s bigint;
    v_a bigint; v_b bigint; v_c bigint;
    v_bk_a bigint; v_bk_b bigint;
    v_active integer;
BEGIN
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Desk', 'front_desk') RETURNING staff_id INTO v_desk;
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Trainer', 'general') RETURNING staff_id INTO v_tr;
    INSERT INTO akoma.trainer (trainer_id) VALUES (v_tr);
    INSERT INTO akoma.class_type (name) VALUES ('Test Spin') RETURNING class_type_id INTO v_type;
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
    VALUES (v_type, v_tr, '2025-03-10 07:00+00', '2025-03-10 08:00+00', 2, 'in_person', v_desk) RETURNING session_id INTO v_s;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test A', 'test.a@example.com') RETURNING member_id INTO v_a;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test B', 'test.b@example.com') RETURNING member_id INTO v_b;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test C', 'test.c@example.com') RETURNING member_id INTO v_c;

    -- T1 front desk books for member A
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id)
    VALUES (v_a, v_s, v_desk) RETURNING booking_id INTO v_bk_a;
    RAISE NOTICE 'PASS T1: staff booking % accepted (status=%)', v_bk_a,
        (SELECT status FROM akoma.booking WHERE booking_id = v_bk_a);

    -- T2 member B books for themselves
    INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id)
    VALUES (v_b, v_s, v_b) RETURNING booking_id INTO v_bk_b;
    RAISE NOTICE 'PASS T2: self-booking % accepted', v_bk_b;

    -- T3 no booker / two bookers refused
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id) VALUES (v_c, v_s);
        RAISE EXCEPTION 'FAIL T3a';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T3a: %', SQLERRM; END;
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, booked_by_member_id) VALUES (v_c, v_s, v_desk, v_c);
        RAISE EXCEPTION 'FAIL T3b';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T3b: %', SQLERRM; END;

    -- T4 a member cannot book for someone else
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id) VALUES (v_c, v_s, v_b);
        RAISE EXCEPTION 'FAIL T4';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T4: %', SQLERRM; END;

    -- T5 second ACTIVE booking for the same member + session refused (booking-95 case)
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_a, v_s, v_desk);
        RAISE EXCEPTION 'FAIL T5';
    EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS T5: %', SQLERRM; END;

    -- T6 cancellation without who refused; proper cancellation; rebooking = new row
    BEGIN
        UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now() WHERE booking_id = v_bk_a;
        RAISE EXCEPTION 'FAIL T6a';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T6a: %', SQLERRM; END;
    UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now(), cancelled_by_member_id = v_a
    WHERE booking_id = v_bk_a;
    INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id) VALUES (v_a, v_s, v_a);
    RAISE NOTICE 'PASS T6b: cancelled booking kept; member A rebooked as a new row (% rows for A)',
        (SELECT count(*) FROM akoma.booking WHERE member_id = v_a);

    -- T7 cancelled before it was booked refused
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_at, booked_by_staff_id, status, cancelled_at, cancelled_by_staff_id)
        VALUES (v_c, v_s, '2025-03-01 10:00+00', v_desk, 'cancelled', '2025-02-28 10:00+00', v_desk);
        RAISE EXCEPTION 'FAIL T7';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T7: %', SQLERRM; END;

    -- T8 duplicate legacy id refused
    UPDATE akoma.booking SET legacy_booking_id = 9001 WHERE booking_id = v_bk_b;
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, status, cancelled_at, cancelled_by_staff_id, legacy_booking_id)
        VALUES (v_c, v_s, v_desk, 'cancelled', now(), v_desk, 9001);
        RAISE EXCEPTION 'FAIL T8';
    EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS T8: %', SQLERRM; END;

    -- T9 unknown status refused
    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, status) VALUES (v_c, v_s, v_desk, 'attended');
        RAISE EXCEPTION 'FAIL T9';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T9: %', SQLERRM; END;

    -- T10 member / session with bookings cannot be deleted
    BEGIN
        DELETE FROM akoma.member WHERE member_id = v_b;
        RAISE EXCEPTION 'FAIL T10a';
    EXCEPTION WHEN restrict_violation THEN RAISE NOTICE 'PASS T10a: %', SQLERRM; END;
    BEGIN
        DELETE FROM akoma.class_session WHERE session_id = v_s;
        RAISE EXCEPTION 'FAIL T10b';
    EXCEPTION WHEN restrict_violation THEN RAISE NOTICE 'PASS T10b: %', SQLERRM; END;

    -- GAP1 capacity NOT yet enforced: capacity 2, A and B active, C also gets in
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_c, v_s, v_desk);
    SELECT count(*) INTO v_active FROM akoma.booking WHERE session_id = v_s AND status = 'booked';
    RAISE NOTICE 'GAP1 (expected until Activity 4): % active bookings in a session of capacity 2', v_active;

    -- GAP2 one-way status NOT yet enforced: a cancelled booking can be revived
    UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now(), cancelled_by_member_id = v_b WHERE booking_id = v_bk_b;
    UPDATE akoma.booking SET status = 'booked', cancelled_at = NULL, cancelled_by_member_id = NULL WHERE booking_id = v_bk_b;
    RAISE NOTICE 'GAP2 (expected until Activity 4): cancelled booking % was set back to booked', v_bk_b;
END
$$;

SELECT conname AS constraint_name, pg_get_constraintdef(oid) AS definition
FROM   pg_constraint
WHERE  conrelid = 'akoma.booking'::regclass AND contype <> 'n'
ORDER  BY 1;

SELECT indexname, indexdef FROM pg_indexes WHERE schemaname = 'akoma' AND tablename = 'booking' ORDER BY 1;

ROLLBACK;
