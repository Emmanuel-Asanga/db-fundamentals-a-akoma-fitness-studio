-- =====================================================================
-- 06_plan_and_price_checks.sql - NON-DESTRUCTIVE (ends with ROLLBACK).
-- =====================================================================
BEGIN;

DO $$
DECLARE
    v_staff  bigint;
    v_plan   bigint;
    v_amount numeric;
BEGIN
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Owner', 'owner') RETURNING staff_id INTO v_staff;

    -- T1 valid plan accepted
    INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit)
    VALUES ('TEST_MONTHLY', 'Test monthly', 'per month') RETURNING plan_id INTO v_plan;
    RAISE NOTICE 'PASS T1: plan % inserted', v_plan;

    -- T2 lower-case code refused
    BEGIN
        INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('monthly', 'x', 'per month');
        RAISE EXCEPTION 'FAIL T2';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T2: %', SQLERRM; END;

    -- T3 duplicate code refused
    BEGIN
        INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('TEST_MONTHLY', 'Copy', 'per month');
        RAISE EXCEPTION 'FAIL T3';
    EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS T3: %', SQLERRM; END;

    -- T4 valid price accepted
    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
    VALUES (v_plan, 200, DATE '2025-01-20', v_staff);
    RAISE NOTICE 'PASS T4: price 200.00 from 2025-01-20 inserted';

    -- T5 zero and negative prices refused
    BEGIN
        INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
        VALUES (v_plan, 0, DATE '2025-02-01', v_staff);
        RAISE EXCEPTION 'FAIL T5a';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T5a: %', SQLERRM; END;
    BEGIN
        INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
        VALUES (v_plan, -5, DATE '2025-02-01', v_staff);
        RAISE EXCEPTION 'FAIL T5b';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T5b: %', SQLERRM; END;

    -- T6 two prices for the same plan on the same date refused
    BEGIN
        INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
        VALUES (v_plan, 210, DATE '2025-01-20', v_staff);
        RAISE EXCEPTION 'FAIL T6';
    EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS T6: %', SQLERRM; END;

    -- T7 price history: new price from 2025-03-01; price on a date is answerable
    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
    VALUES (v_plan, 220, DATE '2025-03-01', v_staff);
    SELECT amount_ghs INTO v_amount FROM akoma.plan_price
    WHERE plan_id = v_plan AND effective_from <= DATE '2025-02-28'
    ORDER BY effective_from DESC LIMIT 1;
    IF v_amount <> 200 THEN RAISE EXCEPTION 'FAIL T7a: price on 2025-02-28 = %', v_amount; END IF;
    SELECT amount_ghs INTO v_amount FROM akoma.plan_price
    WHERE plan_id = v_plan AND effective_from <= DATE '2025-03-01'
    ORDER BY effective_from DESC LIMIT 1;
    IF v_amount <> 220 THEN RAISE EXCEPTION 'FAIL T7b: price on 2025-03-01 = %', v_amount; END IF;
    RAISE NOTICE 'PASS T7: price on 2025-02-28 = 200.00, on 2025-03-01 = 220.00 (old price kept)';

    -- T8 plan with prices cannot be deleted
    BEGIN
        DELETE FROM akoma.membership_plan WHERE plan_id = v_plan;
        RAISE EXCEPTION 'FAIL T8';
    EXCEPTION WHEN restrict_violation THEN RAISE NOTICE 'PASS T8: %', SQLERRM; END;

    -- T9 staff member who recorded a price cannot be deleted
    BEGIN
        DELETE FROM akoma.staff WHERE staff_id = v_staff;
        RAISE EXCEPTION 'FAIL T9';
    EXCEPTION WHEN restrict_violation THEN RAISE NOTICE 'PASS T9: %', SQLERRM; END;

    -- T10 price for a non-existent plan refused
    BEGIN
        INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
        VALUES (-1, 50, DATE '2025-01-20', v_staff);
        RAISE EXCEPTION 'FAIL T10';
    EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS T10: %', SQLERRM; END;

    -- INFO numeric(10,2) ROUNDS extra decimals instead of refusing them
    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
    VALUES (v_plan, 180.005, DATE '2025-04-01', v_staff) RETURNING amount_ghs INTO v_amount;
    RAISE NOTICE 'INFO: 180.005 was stored as % (rounded to 2 decimals)', v_amount;
END
$$;

SELECT conrelid::regclass AS table_name, conname AS constraint_name, pg_get_constraintdef(oid) AS definition
FROM   pg_constraint
WHERE  conrelid IN ('akoma.membership_plan'::regclass, 'akoma.plan_price'::regclass) AND contype <> 'n'
ORDER  BY 1, 2;

ROLLBACK;
