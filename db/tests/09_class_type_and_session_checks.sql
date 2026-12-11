-- =====================================================================
-- 09_class_type_and_session_checks.sql - NON-DESTRUCTIVE (ends with ROLLBACK).
-- =====================================================================
BEGIN;

DO $$
DECLARE
    v_desk   bigint;
    v_tr1    bigint;
    v_tr2    bigint;
    v_desk_only bigint;
    v_yoga   bigint;
    v_s1     bigint;
BEGIN
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Desk', 'front_desk') RETURNING staff_id INTO v_desk;
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Trainer One', 'general') RETURNING staff_id INTO v_tr1;
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Trainer Two', 'general') RETURNING staff_id INTO v_tr2;
    INSERT INTO akoma.trainer (trainer_id) VALUES (v_tr1), (v_tr2);
    v_desk_only := v_desk;   -- staff member who is NOT a trainer

    -- T1 class type accepted; same name in other case refused
    INSERT INTO akoma.class_type (name, default_capacity, default_duration_minutes)
    VALUES ('Test Yoga', 12, 60) RETURNING class_type_id INTO v_yoga;
    BEGIN
        INSERT INTO akoma.class_type (name) VALUES ('test yoga ');
        RAISE EXCEPTION 'FAIL T1';
    EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS T1: class type ok; duplicate name ignoring case refused (%)', SQLERRM; END;

    -- T2 in-person session accepted (no join details)
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
    VALUES (v_yoga, v_tr1, '2025-03-03 07:00+00', '2025-03-03 08:00+00', 12, 'in_person', v_desk)
    RETURNING session_id INTO v_s1;
    RAISE NOTICE 'PASS T2: in-person session % accepted, status default = %', v_s1,
        (SELECT status FROM akoma.class_session WHERE session_id = v_s1);

    -- T3 virtual session with join details accepted
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id)
    VALUES (v_yoga, v_tr1, '2025-03-03 18:00+00', '2025-03-03 19:00+00', 30, 'virtual', 'https://meet.example.com/yoga', v_desk);
    RAISE NOTICE 'PASS T3: virtual session with join details accepted';

    -- T4 virtual without join details refused (VIR-04)
    BEGIN
        INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
        VALUES (v_yoga, v_tr2, '2025-03-04 18:00+00', '2025-03-04 19:00+00', 30, 'virtual', v_desk);
        RAISE EXCEPTION 'FAIL T4';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T4: %', SQLERRM; END;

    -- T5 in-person WITH join details refused (VIR-04)
    BEGIN
        INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id)
        VALUES (v_yoga, v_tr2, '2025-03-04 07:00+00', '2025-03-04 08:00+00', 12, 'in_person', 'https://x', v_desk);
        RAISE EXCEPTION 'FAIL T5';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T5: %', SQLERRM; END;

    -- T6 delivery mode omitted refused (no default, Q4)
    BEGIN
        INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, created_by_staff_id)
        VALUES (v_yoga, v_tr2, '2025-03-05 07:00+00', '2025-03-05 08:00+00', 12, v_desk);
        RAISE EXCEPTION 'FAIL T6';
    EXCEPTION WHEN not_null_violation THEN RAISE NOTICE 'PASS T6: %', SQLERRM; END;

    -- T7 same trainer, overlapping time, OTHER mode refused (SCH-02 across modes)
    BEGIN
        INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id)
        VALUES (v_yoga, v_tr1, '2025-03-03 07:30+00', '2025-03-03 08:30+00', 30, 'virtual', 'https://meet.example.com/x', v_desk);
        RAISE EXCEPTION 'FAIL T7';
    EXCEPTION WHEN exclusion_violation THEN RAISE NOTICE 'PASS T7: %', SQLERRM; END;

    -- T8 back-to-back (08:00-09:00) accepted; other trainer at 07:00 accepted
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
    VALUES (v_yoga, v_tr1, '2025-03-03 08:00+00', '2025-03-03 09:00+00', 12, 'in_person', v_desk),
           (v_yoga, v_tr2, '2025-03-03 07:00+00', '2025-03-03 08:00+00', 12, 'in_person', v_desk);
    RAISE NOTICE 'PASS T8: back-to-back and different-trainer sessions accepted';

    -- T9 cancellation without who/when refused; proper cancellation frees the slot
    BEGIN
        UPDATE akoma.class_session SET status = 'cancelled' WHERE session_id = v_s1;
        RAISE EXCEPTION 'FAIL T9a';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T9a: %', SQLERRM; END;
    UPDATE akoma.class_session
    SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = v_desk
    WHERE session_id = v_s1;
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
    VALUES (v_yoga, v_tr1, '2025-03-03 07:00+00', '2025-03-03 08:00+00', 12, 'in_person', v_desk);
    RAISE NOTICE 'PASS T9b: cancelled session kept; its slot reused by a new session';

    -- T10 end before start, and capacity 0, refused
    BEGIN
        INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
        VALUES (v_yoga, v_tr2, '2025-03-06 08:00+00', '2025-03-06 07:00+00', 12, 'in_person', v_desk);
        RAISE EXCEPTION 'FAIL T10a';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T10a: %', SQLERRM; END;
    BEGIN
        INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
        VALUES (v_yoga, v_tr2, '2025-03-06 07:00+00', '2025-03-06 08:00+00', 0, 'in_person', v_desk);
        RAISE EXCEPTION 'FAIL T10b';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T10b: %', SQLERRM; END;

    -- T11 session led by a staff member who is not a trainer refused (FK to trainer)
    BEGIN
        INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
        VALUES (v_yoga, v_desk_only, '2025-03-07 07:00+00', '2025-03-07 08:00+00', 12, 'in_person', v_desk);
        RAISE EXCEPTION 'FAIL T11';
    EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS T11: %', SQLERRM; END;

    -- T12 trainer and class type with sessions cannot be deleted
    BEGIN
        DELETE FROM akoma.trainer WHERE trainer_id = v_tr1;
        RAISE EXCEPTION 'FAIL T12a';
    EXCEPTION WHEN restrict_violation THEN RAISE NOTICE 'PASS T12a: %', SQLERRM; END;
    BEGIN
        DELETE FROM akoma.class_type WHERE class_type_id = v_yoga;
        RAISE EXCEPTION 'FAIL T12b';
    EXCEPTION WHEN restrict_violation THEN RAISE NOTICE 'PASS T12b: %', SQLERRM; END;
END
$$;

SELECT conrelid::regclass AS table_name, conname AS constraint_name, pg_get_constraintdef(oid) AS definition
FROM   pg_constraint
WHERE  conrelid IN ('akoma.class_type'::regclass, 'akoma.class_session'::regclass) AND contype <> 'n'
ORDER  BY 1, 2;

ROLLBACK;
