-- =====================================================================
-- 04_member_checks.sql - NON-DESTRUCTIVE (ends with ROLLBACK).
-- =====================================================================
BEGIN;

DO $$
DECLARE
    v_id    bigint;
    v_phone text;
BEGIN
    -- T1 valid member accepted; phone keeps its leading zero; default status
    INSERT INTO akoma.member (full_name, email, phone)
    VALUES ('Test Member', 'test.member@example.com', '0244332211')
    RETURNING member_id, phone INTO v_id, v_phone;
    IF v_phone = '0244332211' AND (SELECT status FROM akoma.member WHERE member_id = v_id) = 'active' THEN
        RAISE NOTICE 'PASS T1: member % inserted, phone=%, status=active', v_id, v_phone;
    ELSE
        RAISE EXCEPTION 'FAIL T1';
    END IF;

    -- T2 mixed-case email refused (must be stored lower-case)
    BEGIN
        INSERT INTO akoma.member (full_name, email) VALUES ('Case Test', 'Test.Member@example.com');
        RAISE EXCEPTION 'FAIL T2: mixed-case email accepted';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T2: %', SQLERRM; END;

    -- T3 same email twice refused (DQ-01 cannot recur)
    BEGIN
        INSERT INTO akoma.member (full_name, email) VALUES ('Duplicate', 'test.member@example.com');
        RAISE EXCEPTION 'FAIL T3: duplicate email accepted';
    EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS T3: %', SQLERRM; END;

    -- T4 active member without email refused (DEV-01)
    BEGIN
        INSERT INTO akoma.member (full_name) VALUES ('No Email');
        RAISE EXCEPTION 'FAIL T4: active member without email accepted';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T4: %', SQLERRM; END;

    -- T5 two anonymised members, both without email/phone, accepted
    INSERT INTO akoma.member (full_name, status) VALUES ('Anonymised member', 'anonymised');
    INSERT INTO akoma.member (full_name, status) VALUES ('Anonymised member', 'anonymised');
    RAISE NOTICE 'PASS T5: two anonymised members with NULL email accepted';

    -- T6 anonymising while keeping contact details refused
    BEGIN
        UPDATE akoma.member SET status = 'anonymised' WHERE member_id = v_id;
        RAISE EXCEPTION 'FAIL T6: anonymised member kept email/phone';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T6: %', SQLERRM; END;

    -- T7 correct anonymisation accepted
    UPDATE akoma.member
    SET    status = 'anonymised', full_name = 'Anonymised member', email = NULL, phone = NULL
    WHERE  member_id = v_id;
    RAISE NOTICE 'PASS T7: member % anonymised correctly', v_id;

    -- T8 unknown status refused
    BEGIN
        INSERT INTO akoma.member (full_name, email, status) VALUES ('Bad Status', 'bad.status@example.com', 'left');
        RAISE EXCEPTION 'FAIL T8: status left accepted';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T8: %', SQLERRM; END;

    -- T9 malformed email refused
    BEGIN
        INSERT INTO akoma.member (full_name, email) VALUES ('Bad Email', 'not-an-email');
        RAISE EXCEPTION 'FAIL T9: malformed email accepted';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T9: %', SQLERRM; END;

    -- T10 phone with letters / blank refused
    BEGIN
        INSERT INTO akoma.member (full_name, email, phone) VALUES ('Bad Phone', 'bad.phone@example.com', '024-ABC');
        RAISE EXCEPTION 'FAIL T10: bad phone accepted';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T10: %', SQLERRM; END;

    -- T11 blank name refused
    BEGIN
        INSERT INTO akoma.member (full_name, email) VALUES ('  ', 'blank.name@example.com');
        RAISE EXCEPTION 'FAIL T11: blank name accepted';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS T11: %', SQLERRM; END;
END
$$;

SELECT conname AS constraint_name, pg_get_constraintdef(oid) AS definition
FROM   pg_constraint
WHERE  conrelid = 'akoma.member'::regclass AND contype <> 'n'
ORDER  BY 1;

ROLLBACK;
