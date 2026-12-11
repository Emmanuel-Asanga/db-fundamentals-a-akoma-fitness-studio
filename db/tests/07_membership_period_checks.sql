-- =====================================================================
-- 07_membership_period_checks.sql - NON-DESTRUCTIVE (ends with ROLLBACK).
-- Exclusion violations have SQLSTATE 23P01 (exclusion_violation).
-- =====================================================================
BEGIN;

DO $$
DECLARE
    v_staff  bigint;
    v_kwame  bigint;
    v_yaa    bigint;
    v_payg   bigint;
    v_month  bigint;
    v_code   text;
BEGIN
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Desk', 'front_desk') RETURNING staff_id INTO v_staff;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test Kwame', 'test.kwame@example.com') RETURNING member_id INTO v_kwame;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test Yaa',   'test.yaa@example.com')   RETURNING member_id INTO v_yaa;
    INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('TEST_PAYG', 'Test PAYG', 'per class') RETURNING plan_id INTO v_payg;
    INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('TEST_MONTH', 'Test monthly', 'per month') RETURNING plan_id INTO v_month;

    -- T1 first, open-ended period accepted
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
    VALUES (v_kwame, v_payg, DATE '2025-01-20', v_staff);
    RAISE NOTICE 'PASS T1: Kwame on PAYG from 2025-01-20 (open)';

    -- T2 a second CURRENT period for the same member refused (one plan at a time)
    BEGIN
        INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
        VALUES (v_kwame, v_month, DATE '2025-02-10', v_staff);
        RAISE EXCEPTION 'FAIL T2: two current plans accepted';
    EXCEPTION WHEN exclusion_violation THEN RAISE NOTICE 'PASS T2: %', SQLERRM; END;

    -- T3 plan change = close old period + open new one on the same date
    UPDATE akoma.membership_period SET end_date = DATE '2025-02-10'
    WHERE  member_id = v_kwame AND end_date IS NULL;
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
    VALUES (v_kwame, v_month, DATE '2025-02-10', v_staff);
    RAISE NOTICE 'PASS T3: plan change on 2025-02-10 accepted (periods touch, do not overlap)';

    -- T4 plan on a date: day before change = PAYG, change day = MONTHLY
    SELECT p.plan_code INTO v_code
    FROM akoma.membership_period mp JOIN akoma.membership_plan p USING (plan_id)
    WHERE mp.member_id = v_kwame AND mp.start_date <= DATE '2025-02-09'
      AND (mp.end_date IS NULL OR DATE '2025-02-09' < mp.end_date);
    IF v_code IS DISTINCT FROM 'TEST_PAYG' THEN RAISE EXCEPTION 'FAIL T4a: % on 2025-02-09', v_code; END IF;
    SELECT p.plan_code INTO v_code
    FROM akoma.membership_period mp JOIN akoma.membership_plan p USING (plan_id)
    WHERE mp.member_id = v_kwame AND mp.start_date <= DATE '2025-02-10'
      AND (mp.end_date IS NULL OR DATE '2025-02-10' < mp.end_date);
    IF v_code IS DISTINCT FROM 'TEST_MONTH' THEN RAISE EXCEPTION 'FAIL T4b: % on 2025-02-10', v_code; END IF;
    RAISE NOTICE 'PASS T4: 2025-02-09 -> TEST_PAYG, 2025-02-10 -> TEST_MONTH (old plan kept)';

    -- T5 back-dated period overlapping history refused
    BEGIN
        INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
        VALUES (v_kwame, v_month, DATE '2025-02-01', DATE '2025-02-05', v_staff);
        RAISE EXCEPTION 'FAIL T5: overlapping past period accepted';
    EXCEPTION WHEN exclusion_violation THEN RAISE NOTICE 'PASS T5: %', SQLERRM; END;

    -- T6 zero-length period refused (end = start)
    BEGIN
        INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
        VALUES (v_yaa, v_month, DATE '2025-01-20', DATE '2025-01-20', v_staff);
        RAISE EXCEPTION 'FAIL T6';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T6: %', SQLERRM; END;

    -- T7 end before start refused
    BEGIN
        INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
        VALUES (v_yaa, v_month, DATE '2025-02-14', DATE '2025-01-20', v_staff);
        RAISE EXCEPTION 'FAIL T7';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T7: %', SQLERRM; END;

    -- T8 a different member on the same dates is fine (rule is per member)
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
    VALUES (v_yaa, v_month, DATE '2025-01-20', DATE '2025-01-31', v_staff);
    RAISE NOTICE 'PASS T8: Yaa on overlapping dates accepted (different member)';

    -- T9 gap allowed when a member leaves and returns (PLN-10, AMB-14)
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
    VALUES (v_yaa, v_payg, DATE '2025-02-14', v_staff);
    SELECT p.plan_code INTO v_code
    FROM akoma.membership_period mp JOIN akoma.membership_plan p USING (plan_id)
    WHERE mp.member_id = v_yaa AND mp.start_date <= DATE '2025-02-05'
      AND (mp.end_date IS NULL OR DATE '2025-02-05' < mp.end_date);
    IF v_code IS NOT NULL THEN RAISE EXCEPTION 'FAIL T9: plan found in gap'; END IF;
    RAISE NOTICE 'PASS T9: gap 2025-01-31..2025-02-13 allowed; 2025-02-05 -> no plan';

    -- T10 member with plan history cannot be deleted
    BEGIN
        DELETE FROM akoma.member WHERE member_id = v_kwame;
        RAISE EXCEPTION 'FAIL T10';
    EXCEPTION WHEN restrict_violation THEN RAISE NOTICE 'PASS T10: %', SQLERRM; END;

    -- T11 plan used in history cannot be deleted
    BEGIN
        DELETE FROM akoma.membership_plan WHERE plan_id = v_payg;
        RAISE EXCEPTION 'FAIL T11';
    EXCEPTION WHEN restrict_violation THEN RAISE NOTICE 'PASS T11: %', SQLERRM; END;
END
$$;

SELECT conname AS constraint_name, pg_get_constraintdef(oid) AS definition
FROM   pg_constraint
WHERE  conrelid = 'akoma.membership_period'::regclass AND contype <> 'n'
ORDER  BY 1;

ROLLBACK;
