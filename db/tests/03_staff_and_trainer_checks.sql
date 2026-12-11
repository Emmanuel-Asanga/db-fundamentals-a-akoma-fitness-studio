-- =====================================================================
-- 03_staff_and_trainer_checks.sql
-- NON-DESTRUCTIVE: everything runs inside one transaction that is ROLLED
-- BACK at the end, so no test rows remain. (Identity numbers used by the
-- test are not reused afterwards - gaps in ids are normal and harmless.)
-- Each test prints PASS via NOTICE; any FAIL stops the script.
-- =====================================================================
BEGIN;

DO $$
DECLARE
    v_staff  bigint;
    v_active boolean;
    v_created timestamptz;
BEGIN
    -- T1 valid staff row accepted, defaults applied
    INSERT INTO akoma.staff (full_name, role)
    VALUES ('Smoke Test Manager', 'manager')
    RETURNING staff_id, is_active, created_at INTO v_staff, v_active, v_created;
    IF v_active IS TRUE AND v_created IS NOT NULL THEN
        RAISE NOTICE 'PASS T1: staff % inserted; is_active=% created_at=%', v_staff, v_active, v_created;
    ELSE
        RAISE EXCEPTION 'FAIL T1: defaults not applied';
    END IF;

    -- T2 role "trainer" refused (being a trainer = row in akoma.trainer)
    BEGIN
        INSERT INTO akoma.staff (full_name, role) VALUES ('Bad Role', 'trainer');
        RAISE EXCEPTION 'FAIL T2: role trainer accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS T2: %', SQLERRM;
    END;

    -- T2b role "general" accepted (DEV-02: trainer who only teaches)
    INSERT INTO akoma.staff (full_name, role) VALUES ('Teaching Only', 'general');
    RAISE NOTICE 'PASS T2b: role general accepted';

    -- T3 blank name refused
    BEGIN
        INSERT INTO akoma.staff (full_name, role) VALUES ('   ', 'front_desk');
        RAISE EXCEPTION 'FAIL T3: blank name accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'PASS T3: %', SQLERRM;
    END;

    -- T4 only one system row
    INSERT INTO akoma.staff (full_name, role) VALUES ('Smoke Test System', 'system');
    BEGIN
        INSERT INTO akoma.staff (full_name, role) VALUES ('Second System', 'system');
        RAISE EXCEPTION 'FAIL T4: second system row accepted';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'PASS T4: %', SQLERRM;
    END;

    -- T5 typed id refused (GENERATED ALWAYS)
    BEGIN
        INSERT INTO akoma.staff (staff_id, full_name, role) VALUES (999, 'Typed Id', 'manager');
        RAISE EXCEPTION 'FAIL T5: typed staff_id accepted';
    EXCEPTION WHEN SQLSTATE '428C9' THEN
        RAISE NOTICE 'PASS T5: %', SQLERRM;
    END;

    -- T6 staff member becomes a trainer
    INSERT INTO akoma.trainer (trainer_id) VALUES (v_staff);
    RAISE NOTICE 'PASS T6: staff % is now a trainer', v_staff;

    -- T7 same staff member cannot be a trainer twice (PK => 0..1)
    BEGIN
        INSERT INTO akoma.trainer (trainer_id) VALUES (v_staff);
        RAISE EXCEPTION 'FAIL T7: duplicate trainer accepted';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'PASS T7: %', SQLERRM;
    END;

    -- T8 trainer must be an existing staff member (FK)
    BEGIN
        INSERT INTO akoma.trainer (trainer_id) VALUES (-1);
        RAISE EXCEPTION 'FAIL T8: trainer without staff accepted';
    EXCEPTION WHEN foreign_key_violation THEN
        RAISE NOTICE 'PASS T8: %', SQLERRM;
    END;

    -- T9 staff member who is a trainer cannot be deleted (ON DELETE RESTRICT)
    BEGIN
        DELETE FROM akoma.staff WHERE staff_id = v_staff;
        RAISE EXCEPTION 'FAIL T9: trainer''s staff row deleted';
    -- ON DELETE RESTRICT reports restrict_violation (23001); a default
    -- NO ACTION key would report foreign_key_violation (23503) instead.
    -- Catching 23001 therefore also proves the key really is RESTRICT.
    EXCEPTION WHEN restrict_violation THEN
        RAISE NOTICE 'PASS T9: %', SQLERRM;
    END;
END
$$;

-- Catalogue evidence: constraints on both tables
SELECT conrelid::regclass AS table_name,
       conname            AS constraint_name,
       pg_get_constraintdef(oid) AS definition
FROM   pg_constraint
WHERE  conrelid IN ('akoma.staff'::regclass, 'akoma.trainer'::regclass)
ORDER  BY 1, 2;

ROLLBACK;
