-- =====================================================================
-- 18_history_audit_privileges_checks.sql - NON-DESTRUCTIVE (ROLLBACK).
-- Activity 5: history rules (H), audit (U), privileges (PV).
-- Run as postgres (a superuser counts as akoma_admin).
-- =====================================================================
\ir _room_helper.sql
BEGIN;

DO $$
DECLARE
    v_sys bigint; v_owner bigint; v_desk bigint; v_tr bigint; v_type bigint; v_plan bigint;
    v_m bigint; v_m2 bigint; v_m3 bigint;
    v_s bigint; v_s2 bigint; v_past bigint;
    v_p1 bigint; v_bk bigint; v_note bigint;
    v_a  akoma.audit_log%ROWTYPE;
BEGIN
    -- S0 bootstrap: the system identity exists and an admin may act as it
    SELECT staff_id INTO v_sys FROM akoma.staff WHERE role = 'system';
    IF v_sys IS NULL THEN RAISE EXCEPTION 'FAIL S0: system row missing'; END IF;
    PERFORM akoma.set_actor_staff(v_sys);
    RAISE NOTICE 'PASS S0: system identity % exists; admin acting as it', v_sys;

    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Owner', 'owner')      RETURNING staff_id INTO v_owner;
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Desk',  'front_desk') RETURNING staff_id INTO v_desk;
    INSERT INTO akoma.staff (full_name, role) VALUES ('Test Trainer', 'general')  RETURNING staff_id INTO v_tr;
    INSERT INTO akoma.trainer (trainer_id) VALUES (v_tr);
    INSERT INTO akoma.class_type (name) VALUES ('Test Pilates') RETURNING class_type_id INTO v_type;
    INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('TEST_PLAN', 'Test plan', 'per month') RETURNING plan_id INTO v_plan;
    INSERT INTO akoma.member (full_name, email, phone) VALUES ('Test M',  'test.m@example.com', '0201234567') RETURNING member_id INTO v_m;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test M2', 'test.m2@example.com') RETURNING member_id INTO v_m2;
    INSERT INTO akoma.member (full_name, email) VALUES ('Test M3', 'test.m3@example.com') RETURNING member_id INTO v_m3;
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)   -- PLN-09 (AK012): v_m3 books in PV6
    VALUES (v_m3, v_plan, current_date, v_desk);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, v_tr, now() + interval '1 day', now() + interval '1 day 1 hour', 5, 'in_person', v_desk, pg_temp.room()) RETURNING session_id INTO v_s;
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, v_tr, now() + interval '2 days', now() + interval '2 days 1 hour', 5, 'in_person', v_desk, pg_temp.room()) RETURNING session_id INTO v_s2;
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, v_tr, now() - interval '10 days', now() - interval '10 days' + interval '1 hour', 5, 'in_person', v_desk, pg_temp.room()) RETURNING session_id INTO v_past;

    -- ================= H: membership periods =================
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
    VALUES (v_m, v_plan, DATE '2025-01-20', v_desk) RETURNING period_id INTO v_p1;

    PERFORM akoma.set_actor_staff(v_desk);
    UPDATE akoma.membership_period SET end_date = DATE '2025-02-10' WHERE period_id = v_p1;
    RAISE NOTICE 'PASS H1a: front desk closed period % (end_date set once)', v_p1;

    BEGIN
        UPDATE akoma.membership_period SET end_date = DATE '2025-02-12' WHERE period_id = v_p1;
        RAISE EXCEPTION 'FAIL H1b: front desk changed a set end_date';
    EXCEPTION WHEN SQLSTATE 'AK006' THEN RAISE NOTICE 'PASS H1b: %', SQLERRM; END;

    PERFORM akoma.set_actor_staff(v_owner);
    UPDATE akoma.membership_period SET end_date = DATE '2025-02-12' WHERE period_id = v_p1;
    RAISE NOTICE 'PASS H1c: owner corrected end_date 2025-02-10 -> 2025-02-12 (audited, see U3)';
    PERFORM akoma.set_actor_staff(v_desk);

    BEGIN
        UPDATE akoma.membership_period SET start_date = DATE '2025-01-21' WHERE period_id = v_p1;
        RAISE EXCEPTION 'FAIL H2';
    EXCEPTION WHEN SQLSTATE 'AK006' THEN RAISE NOTICE 'PASS H2: %', SQLERRM; END;

    BEGIN
        INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
        VALUES (v_m, v_plan, DATE '2025-01-01', DATE '2025-01-10', v_desk);
        RAISE EXCEPTION 'FAIL H3: period inserted before existing history';
    EXCEPTION WHEN SQLSTATE 'AK006' THEN RAISE NOTICE 'PASS H3: %', SQLERRM; END;

    BEGIN
        DELETE FROM akoma.membership_period WHERE period_id = v_p1;
        RAISE EXCEPTION 'FAIL H4';
    EXCEPTION WHEN SQLSTATE 'AK009' THEN RAISE NOTICE 'PASS H4: %', SQLERRM; END;

    -- ================= H: prices =================
    BEGIN
        INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
        VALUES (v_plan, 100, current_date - 1, v_desk);
        RAISE EXCEPTION 'FAIL H5: back-dated price accepted';
    EXCEPTION WHEN SQLSTATE 'AK007' THEN RAISE NOTICE 'PASS H5: %', SQLERRM; END;

    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
    VALUES (v_plan, 100, current_date, v_desk), (v_plan, 120, current_date + 30, v_desk);
    RAISE NOTICE 'PASS H6: price from today and future price accepted';

    BEGIN
        UPDATE akoma.plan_price SET amount_ghs = 1 WHERE plan_id = v_plan;
        RAISE EXCEPTION 'FAIL H7';
    EXCEPTION WHEN SQLSTATE 'AK007' THEN RAISE NOTICE 'PASS H7: %', SQLERRM; END;

    BEGIN
        DELETE FROM akoma.plan_price WHERE plan_id = v_plan;
        RAISE EXCEPTION 'FAIL H8';
    EXCEPTION WHEN SQLSTATE 'AK009' THEN RAISE NOTICE 'PASS H8: %', SQLERRM; END;

    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
    VALUES (v_plan, 90, DATE '2025-01-20', v_sys);
    RAISE NOTICE 'PASS H9: legacy import (admin + system actor) recorded a 2025-01-20 price';

    -- ================= H: never delete, final states =================
    -- 2026-12-12 (PLN-09, AK012): v_m's only period ended in 2025, so give a plan from today before booking.
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (v_m, v_plan, current_date, v_desk);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id) VALUES (v_m, v_s, v_m) RETURNING booking_id INTO v_bk;
    BEGIN
        DELETE FROM akoma.booking WHERE booking_id = v_bk;
        RAISE EXCEPTION 'FAIL H10';
    EXCEPTION WHEN SQLSTATE 'AK009' THEN RAISE NOTICE 'PASS H10: %', SQLERRM; END;

    BEGIN
        DELETE FROM akoma.class_session WHERE session_id = v_s;
        RAISE EXCEPTION 'FAIL H11a';
    EXCEPTION WHEN SQLSTATE 'AK009' THEN RAISE NOTICE 'PASS H11a: %', SQLERRM; END;
    UPDATE akoma.class_session SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = v_desk WHERE session_id = v_s;
    BEGIN
        UPDATE akoma.class_session SET capacity = 10 WHERE session_id = v_s;
        RAISE EXCEPTION 'FAIL H11b';
    EXCEPTION WHEN SQLSTATE 'AK003' THEN RAISE NOTICE 'PASS H11b: %', SQLERRM; END;

    -- 2026-12-12 (AMB-47): a member with NO history may now be deleted, so H12a
    -- deletes v_m (plan history and a booking) and, after anonymising, v_m2.
    BEGIN
        DELETE FROM akoma.member WHERE member_id = v_m;
        RAISE EXCEPTION 'FAIL H12a';
    EXCEPTION WHEN SQLSTATE 'AK009' THEN RAISE NOTICE 'PASS H12a: %', SQLERRM; END;
    UPDATE akoma.member SET status = 'anonymised', full_name = 'Anonymised member', email = NULL, phone = NULL WHERE member_id = v_m2;
    BEGIN
        DELETE FROM akoma.member WHERE member_id = v_m2;
        RAISE EXCEPTION 'FAIL H12a2';
    EXCEPTION WHEN SQLSTATE 'AK009' THEN RAISE NOTICE 'PASS H12a2: anonymised member is history: %', SQLERRM; END;
    BEGIN
        UPDATE akoma.member SET full_name = 'Back again' WHERE member_id = v_m2;
        RAISE EXCEPTION 'FAIL H12b';
    EXCEPTION WHEN SQLSTATE 'AK006' THEN RAISE NOTICE 'PASS H12b: %', SQLERRM; END;

    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id)
    VALUES (v_m, 'health', 'Knee injury - avoid jumping', v_desk) RETURNING note_id INTO v_note;
    BEGIN
        UPDATE akoma_private.member_note SET content = 'edited' WHERE note_id = v_note;
        RAISE EXCEPTION 'FAIL H13';
    EXCEPTION WHEN SQLSTATE 'AK006' THEN RAISE NOTICE 'PASS H13: %', SQLERRM; END;

    -- ================= U: audit =================
    SELECT * INTO v_a FROM akoma.audit_log WHERE entity_name = 'member' AND record_id = v_m AND action = 'insert';
    IF v_a.changed_by_staff_id = v_sys AND NOT (v_a.new_values ? 'email') AND v_a.new_values ? 'status' THEN
        RAISE NOTICE 'PASS U1: member insert audited, actor = system %, email/phone/name not copied: %', v_sys, v_a.new_values;
    ELSE RAISE EXCEPTION 'FAIL U1: %', row_to_json(v_a); END IF;

    SELECT * INTO v_a FROM akoma.audit_log WHERE entity_name = 'booking' AND record_id = v_bk AND action = 'insert';
    IF v_a.changed_by_member_id = v_m AND v_a.changed_by_staff_id IS NULL THEN
        RAISE NOTICE 'PASS U2: booking % audited with actor = member % (from booked_by_member_id)', v_bk, v_m;
    ELSE RAISE EXCEPTION 'FAIL U2: %', row_to_json(v_a); END IF;

    SELECT * INTO v_a FROM akoma.audit_log
    WHERE entity_name = 'membership_period' AND record_id = v_p1 AND action = 'update'
      AND old_values ->> 'end_date' = '2025-02-10';
    IF v_a.changed_by_staff_id = v_owner AND v_a.new_values ->> 'end_date' = '2025-02-12' THEN
        RAISE NOTICE 'PASS U3: correction audited: owner %, end_date % -> %', v_owner, v_a.old_values ->> 'end_date', v_a.new_values ->> 'end_date';
    ELSE RAISE EXCEPTION 'FAIL U3: %', row_to_json(v_a); END IF;

    SELECT * INTO v_a FROM akoma.audit_log WHERE entity_name = 'member_note' AND record_id = v_note;
    IF v_a.old_values IS NULL AND v_a.new_values IS NULL AND v_a.changed_by_staff_id = v_desk THEN
        RAISE NOTICE 'PASS U4: note % audited (who/when) with NO content copied', v_note;
    ELSE RAISE EXCEPTION 'FAIL U4: %', row_to_json(v_a); END IF;

    SELECT * INTO v_a FROM akoma.audit_log WHERE entity_name = 'member' AND record_id = v_m2 AND action = 'update';
    IF (v_a.new_values ->> 'personal_details_changed')::boolean AND NOT (v_a.old_values ? 'email') THEN
        RAISE NOTICE 'PASS U5: anonymisation audited without keeping the old email: %', v_a.old_values;
    ELSE RAISE EXCEPTION 'FAIL U5: %', row_to_json(v_a); END IF;

    PERFORM set_config('akoma.actor_staff_id', '', true);
    BEGIN
        INSERT INTO akoma.class_type (name) VALUES ('No Actor Type');
        RAISE EXCEPTION 'FAIL U6: change without actor accepted';
    EXCEPTION WHEN SQLSTATE 'AK008' THEN RAISE NOTICE 'PASS U6: %', SQLERRM; END;
    PERFORM akoma.set_actor_staff(v_desk);

    BEGIN
        UPDATE akoma.audit_log SET action = 'delete' WHERE audit_id = v_a.audit_id;
        RAISE EXCEPTION 'FAIL U7a';
    EXCEPTION WHEN SQLSTATE 'AK009' THEN RAISE NOTICE 'PASS U7a: %', SQLERRM; END;
    BEGIN
        DELETE FROM akoma.audit_log WHERE audit_id = v_a.audit_id;
        RAISE EXCEPTION 'FAIL U7b';
    EXCEPTION WHEN SQLSTATE 'AK009' THEN RAISE NOTICE 'PASS U7b: %', SQLERRM; END;
    BEGIN
        EXECUTE 'TRUNCATE akoma.audit_log';
        RAISE EXCEPTION 'FAIL U7c';
    EXCEPTION WHEN SQLSTATE 'AK009' THEN RAISE NOTICE 'PASS U7c: %', SQLERRM; END;

    -- ================= PV: privileges (act as the application role) =================
    SET LOCAL ROLE akoma_app_role;

    BEGIN
        INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id, new_values)
        VALUES ('booking', 1, 'insert', v_desk, '{}');
        RAISE EXCEPTION 'FAIL PV1';
    EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS PV1: app cannot write the audit log (%)', SQLERRM; END;

    BEGIN
        DELETE FROM akoma.booking WHERE booking_id = v_bk;
        RAISE EXCEPTION 'FAIL PV2';
    EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS PV2: app cannot delete bookings (%)', SQLERRM; END;

    BEGIN
        PERFORM 1 FROM akoma_private.member_note;
        RAISE EXCEPTION 'FAIL PV3';
    EXCEPTION WHEN insufficient_privilege THEN RAISE NOTICE 'PASS PV3: app cannot read member notes (%)', SQLERRM; END;

    BEGIN
        PERFORM akoma.set_actor_staff(v_sys);
        RAISE EXCEPTION 'FAIL PV4';
    EXCEPTION WHEN SQLSTATE 'AK008' THEN RAISE NOTICE 'PASS PV4: %', SQLERRM; END;

    BEGIN
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_m3, v_past, v_sys);
        RAISE EXCEPTION 'FAIL PV5: app used the legacy exemption';
    -- Phase 9 Activity 9 (DEF-02 fix): the app may no longer name the system identity at
    -- all, so the refusal now comes earlier (AK008) instead of from the booking window (AK002).
    EXCEPTION WHEN SQLSTATE 'AK008' THEN RAISE NOTICE 'PASS PV5: app cannot name the system actor, so cannot use the legacy exemption (%)', SQLERRM; END;

    PERFORM akoma.set_actor_staff(v_desk);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_m3, v_s2, v_desk);
    RAISE NOTICE 'PASS PV6: app booked normally; audit row written by the trigger: %',
        (SELECT count(*) FROM akoma.audit_log WHERE entity_name = 'booking' AND changed_by_staff_id = v_desk AND changed_at = now());

    RESET ROLE;
END
$$;

-- Evidence: what this test wrote to the audit log (inside the transaction)
SELECT entity_name, action, count(*) AS audit_rows
FROM   akoma.audit_log
WHERE  changed_at = now()
GROUP  BY 1, 2
ORDER  BY 1, 2;

ROLLBACK;

-- Evidence: triggers and roles installed (read-only)
SELECT event_object_schema || '.' || event_object_table AS table_name,
       trigger_name, action_timing,
       string_agg(event_manipulation, ', ' ORDER BY event_manipulation) AS events
FROM   information_schema.triggers
WHERE  trigger_schema IN ('akoma', 'akoma_private')
GROUP  BY 1, 2, 3
ORDER  BY 1, 2;

SELECT rolname, rolcanlogin FROM pg_roles WHERE rolname LIKE 'akoma%' ORDER BY 1;

SELECT staff_id, full_name, role FROM akoma.staff WHERE role = 'system';
