-- =====================================================================
-- 12_audit_log_and_member_note_checks.sql - NON-DESTRUCTIVE (ROLLBACK).
-- =====================================================================
BEGIN;

DO $$
DECLARE
    v_desk bigint; v_m1 bigint; v_m2 bigint; v_m3 bigint;
    v_n1 bigint; v_n2 bigint; v_other bigint;
BEGIN
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Desk', 'front_desk') RETURNING staff_id INTO v_desk;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test One', 'test.one@example.com') RETURNING member_id INTO v_m1;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test Two', 'test.two@example.com') RETURNING member_id INTO v_m2;

    -- ---------- audit_log ----------
    -- A1 valid insert / update / delete entries accepted; record_id needs no FK
    INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id, new_values)
    VALUES ('booking', 999999, 'insert', v_desk, '{"status":"booked"}');
    INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_member_id, old_values, new_values)
    VALUES ('booking', 999999, 'update', v_m1, '{"status":"booked"}', '{"status":"cancelled"}');
    INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id, old_values)
    VALUES ('plan_price', 999998, 'delete', v_desk, '{"amount_ghs":200}');
    RAISE NOTICE 'PASS A1: insert/update/delete entries accepted (record_id 999999 does not exist - no FK by design)';

    -- A2 no actor / two actors refused (AUD-08)
    BEGIN
        INSERT INTO akoma.audit_log (entity_name, record_id, action, new_values) VALUES ('booking', 1, 'insert', '{}');
        RAISE EXCEPTION 'FAIL A2a';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS A2a: %', SQLERRM; END;
    BEGIN
        INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id, changed_by_member_id, new_values)
        VALUES ('booking', 1, 'insert', v_desk, v_m1, '{}');
        RAISE EXCEPTION 'FAIL A2b';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS A2b: %', SQLERRM; END;

    -- A3 values that do not fit the action refused (insert with old values)
    BEGIN
        INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id, old_values, new_values)
        VALUES ('booking', 1, 'insert', v_desk, '{}', '{}');
        RAISE EXCEPTION 'FAIL A3';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS A3: %', SQLERRM; END;

    -- A4 member_note entry WITH content refused; without content accepted
    BEGIN
        INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id, new_values)
        VALUES ('member_note', 1, 'insert', v_desk, '{"content":"Knee injury"}');
        RAISE EXCEPTION 'FAIL A4a: note content copied into audit log';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS A4a: %', SQLERRM; END;
    INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id)
    VALUES ('member_note', 1, 'insert', v_desk);
    RAISE NOTICE 'PASS A4b: member_note audit entry without content accepted';

    -- A5 unknown table / action refused
    BEGIN
        INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id, new_values)
        VALUES ('payments', 1, 'insert', v_desk, '{}');
        RAISE EXCEPTION 'FAIL A5';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS A5: %', SQLERRM; END;

    -- A6 an actor who appears in the log cannot be deleted
    BEGIN
        DELETE FROM akoma.staff WHERE staff_id = v_desk;
        RAISE EXCEPTION 'FAIL A6';
    EXCEPTION WHEN restrict_violation THEN RAISE NOTICE 'PASS A6: %', SQLERRM; END;

    -- ---------- member_note ----------
    -- N1 note accepted; correction superseding it accepted
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id)
    VALUES (v_m1, 'health', 'Knee injury - avoid jumping', v_desk) RETURNING note_id INTO v_n1;
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id)
    VALUES (v_m1, 'health', 'Cleared for HIIT by physio', v_desk, v_n1) RETURNING note_id INTO v_n2;
    RAISE NOTICE 'PASS N1: note % superseded by note % (old note kept)', v_n1, v_n2;

    -- N2 superseding the same note twice refused (chain cannot fork)
    BEGIN
        INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id)
        VALUES (v_m1, 'health', 'Another correction', v_desk, v_n1);
        RAISE EXCEPTION 'FAIL N2';
    EXCEPTION WHEN unique_violation THEN RAISE NOTICE 'PASS N2: %', SQLERRM; END;

    -- N3 superseding ANOTHER member's note refused (composite FK)
    BEGIN
        INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id)
        VALUES (v_m2, 'goal', 'Wrong member', v_desk, v_n2);
        RAISE EXCEPTION 'FAIL N3';
    EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS N3: %', SQLERRM; END;

    -- N4 blank content / unknown category refused
    BEGIN
        INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (v_m2, 'goal', '  ', v_desk);
        RAISE EXCEPTION 'FAIL N4a';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS N4a: %', SQLERRM; END;
    BEGIN
        INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (v_m2, 'gossip', 'x', v_desk);
        RAISE EXCEPTION 'FAIL N4b';
    EXCEPTION WHEN check_violation THEN RAISE NOTICE 'PASS N4b: %', SQLERRM; END;

    -- N5 member with notes cannot be deleted. Uses a member who has ONLY a
    -- note (no audit entries), so the refusal must come from the note FK.
    INSERT INTO akoma.member (full_name, email) VALUES ('Test Three', 'test.three@example.com') RETURNING member_id INTO v_m3;
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id)
    VALUES (v_m3, 'preference', 'Prefers morning classes', v_desk);
    BEGIN
        DELETE FROM akoma.member WHERE member_id = v_m3;
        RAISE EXCEPTION 'FAIL N5';
    EXCEPTION WHEN restrict_violation THEN RAISE NOTICE 'PASS N5: %', SQLERRM; END;

    -- N6 deleting only the superseded (older) note refused - chain stays intact
    BEGIN
        DELETE FROM akoma_private.member_note WHERE note_id = v_n1;
        RAISE EXCEPTION 'FAIL N6';
    EXCEPTION WHEN foreign_key_violation THEN RAISE NOTICE 'PASS N6: %', SQLERRM; END;

    -- N7 retention: all notes of the member removed in ONE statement (NO ACTION)
    DELETE FROM akoma_private.member_note WHERE member_id = v_m1;
    SELECT count(*) INTO v_other FROM akoma_private.member_note WHERE member_id = v_m1;
    IF v_other <> 0 THEN RAISE EXCEPTION 'FAIL N7'; END IF;
    RAISE NOTICE 'PASS N7: whole note chain of member % removed in one DELETE (retention)', v_m1;
END
$$;

SELECT conrelid::regclass AS table_name, conname AS constraint_name, pg_get_constraintdef(oid) AS definition
FROM   pg_constraint
WHERE  conrelid IN ('akoma.audit_log'::regclass, 'akoma_private.member_note'::regclass) AND contype <> 'n'
ORDER  BY 1, 2;

ROLLBACK;
