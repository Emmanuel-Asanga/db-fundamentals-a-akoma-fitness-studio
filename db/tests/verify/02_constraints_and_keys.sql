-- =====================================================================
-- verify/02_constraints_and_keys.sql - NON-DESTRUCTIVE (ROLLBACK).
-- Final consolidated version of the Activity 3 per-table tests, valid with
-- all later rules active (actor set; deletes of history refused first by
-- guards). For each table: valid rows ACCEPTED, invalid rows REJECTED by the
-- named rule; then every kind of referential action is exercised.
-- Helper: expect(label, sql, sqlstate) runs sql and requires that error.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir ../_room_helper.sql
BEGIN;

CREATE FUNCTION pg_temp.expect(p_label text, p_sql text, p_state text)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_state text; v_msg text;
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
        -- p_state may list alternatives 'A|B' (RESTRICT: 23001 on PostgreSQL 18, 23503 on 16/17)
        IF v_state = ANY (string_to_array(p_state, '|')) THEN
            RAISE NOTICE 'PASS %: rejected [%] %', p_label, v_state, v_msg;
            RETURN;
        END IF;
        RAISE EXCEPTION 'FAIL %: expected SQLSTATE %, got [%] %', p_label, p_state, v_state, v_msg;
    END;
    RAISE EXCEPTION 'FAIL %: statement was ACCEPTED but should be rejected: %', p_label, p_sql;
END;
$$;

DO $$
DECLARE
    v_sys bigint; v_desk bigint; v_tr bigint; v_tr2 bigint; v_desk_only bigint;
    v_plan bigint; v_type bigint; v_m bigint; v_m2 bigint; v_s bigint; v_bk bigint; v_n1 bigint; v_n2 bigint;
BEGIN
    SELECT staff_id INTO v_sys FROM akoma.staff WHERE role = 'system';
    PERFORM akoma.set_actor_staff(v_sys);

    -- ---------- VALID rows accepted ----------
    INSERT INTO akoma.staff (full_name, role) VALUES ('V Desk', 'front_desk') RETURNING staff_id INTO v_desk;
    INSERT INTO akoma.staff (full_name, role) VALUES ('V Trainer', 'general')  RETURNING staff_id INTO v_tr;
    INSERT INTO akoma.staff (full_name, role) VALUES ('V Trainer 2', 'general') RETURNING staff_id INTO v_tr2;
    INSERT INTO akoma.trainer (trainer_id) VALUES (v_tr), (v_tr2);
    INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('V_PLAN', 'V plan', 'per month') RETURNING plan_id INTO v_plan;
    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (v_plan, 150.00, current_date, v_desk);
    INSERT INTO akoma.class_type (name, default_capacity, default_duration_minutes) VALUES ('V Barre', 10, 45) RETURNING class_type_id INTO v_type;
    INSERT INTO akoma.member (full_name, email, phone) VALUES ('V Member', 'v.member@verify.test', '0244000000') RETURNING member_id INTO v_m;
    INSERT INTO akoma.member (full_name, email) VALUES ('V Member 2', 'v.member2@verify.test') RETURNING member_id INTO v_m2;
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (v_m, v_plan, current_date, v_desk);
    -- 2026-12-12 (PLN-09, AK012): v_m2 is used by booking probes that expect a CHECK error, so it needs a plan too
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (v_m2, v_plan, current_date, v_desk);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, v_tr, now() + interval '1 day', now() + interval '1 day 45 minutes', 10, 'in_person', v_desk, pg_temp.room()) RETURNING session_id INTO v_s;
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id)
    VALUES (v_type, v_tr2, now() + interval '1 day', now() + interval '1 day 45 minutes', 40, 'virtual', 'https://meet.example.com/barre', v_desk);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id) VALUES (v_m, v_s, v_m) RETURNING booking_id INTO v_bk;
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (v_m, 'health', 'V note', v_desk) RETURNING note_id INTO v_n1;
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id) VALUES (v_m, 'health', 'V correction', v_desk, v_n1) RETURNING note_id INTO v_n2;
    RAISE NOTICE 'PASS V1: valid staff, trainers, plan, price, class type, members, period, in-person + virtual sessions, booking, note + correction ACCEPTED';

    -- ---------- INVALID rows rejected (23514 check, 23505 unique, 23502 not null, 23503 FK, 23P01 exclusion, 428C9 identity) ----------
    PERFORM pg_temp.expect('K01 staff role "trainer"',      $q$INSERT INTO akoma.staff (full_name, role) VALUES ('x', 'trainer')$q$, '23514');
    PERFORM pg_temp.expect('K02 staff blank name',          $q$INSERT INTO akoma.staff (full_name, role) VALUES ('  ', 'manager')$q$, '23514');
    PERFORM pg_temp.expect('K03 second system identity',    $q$INSERT INTO akoma.staff (full_name, role) VALUES ('x', 'system')$q$, '23505');
    PERFORM pg_temp.expect('K04 typed identity value',      $q$INSERT INTO akoma.staff (staff_id, full_name, role) VALUES (1, 'x', 'manager')$q$, '428C9');
    PERFORM pg_temp.expect('K05 trainer twice',             format('INSERT INTO akoma.trainer (trainer_id) VALUES (%s)', v_tr), '23505');
    PERFORM pg_temp.expect('K06 trainer without staff',     'INSERT INTO akoma.trainer (trainer_id) VALUES (-1)', '23503');
    PERFORM pg_temp.expect('K07 mixed-case email',          $q$INSERT INTO akoma.member (full_name, email) VALUES ('x', 'Mixed@verify.test')$q$, '23514');
    PERFORM pg_temp.expect('K08 duplicate email',           $q$INSERT INTO akoma.member (full_name, email) VALUES ('x', 'v.member@verify.test')$q$, '23505');
    PERFORM pg_temp.expect('K09 active member, no email',   $q$INSERT INTO akoma.member (full_name) VALUES ('x')$q$, '23514');
    PERFORM pg_temp.expect('K10 anonymised with contact',   $q$INSERT INTO akoma.member (full_name, email, status) VALUES ('x', 'a@verify.test', 'anonymised')$q$, '23514');
    PERFORM pg_temp.expect('K11 phone with letters',        $q$INSERT INTO akoma.member (full_name, email, phone) VALUES ('x', 'p@verify.test', '024-ABC')$q$, '23514');
    PERFORM pg_temp.expect('K12 plan code lower case',      $q$INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('monthly', 'x', 'x')$q$, '23514');
    PERFORM pg_temp.expect('K13 price zero',                format('INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (%s, 0, current_date + 1, %s)', v_plan, v_desk), '23514');
    PERFORM pg_temp.expect('K14 two prices same day',       format('INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (%s, 160, current_date, %s)', v_plan, v_desk), '23505');
    PERFORM pg_temp.expect('K15 overlapping plan periods',  format('INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (%s, %s, current_date + 5, %s)', v_m, v_plan, v_desk), '23P01');
    PERFORM pg_temp.expect('K16 zero-length period',        format('INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id) VALUES (%s, %s, current_date, current_date, %s)', v_m2, v_plan, v_desk), '23514');
    PERFORM pg_temp.expect('K17 class type name ignoring case', $q$INSERT INTO akoma.class_type (name) VALUES ('v barre')$q$, '23505');
    PERFORM pg_temp.expect('K18 virtual without join details', format($q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id) VALUES (%s, %s, now() + interval '5 days', now() + interval '5 days 1 hour', 10, 'virtual', %s)$q$, v_type, v_tr, v_desk), '23514');
    PERFORM pg_temp.expect('K19 in person with join details',  format($q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id, room_id) VALUES (%s, %s, now() + interval '5 days', now() + interval '5 days 1 hour', 10, 'in_person', 'x', %s, pg_temp.room())$q$, v_type, v_tr, v_desk), '23514');
    PERFORM pg_temp.expect('K20 delivery mode missing',        format($q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, created_by_staff_id) VALUES (%s, %s, now() + interval '5 days', now() + interval '5 days 1 hour', 10, %s)$q$, v_type, v_tr, v_desk), '23502');
    PERFORM pg_temp.expect('K21 trainer double-booked across modes', format($q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id) VALUES (%s, %s, now() + interval '1 day 15 minutes', now() + interval '1 day 1 hour', 10, 'virtual', 'https://x', %s)$q$, v_type, v_tr, v_desk), '23P01');
    PERFORM pg_temp.expect('K22 session ends before start',    format($q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id) VALUES (%s, %s, now() + interval '6 days', now() + interval '5 days', 10, 'in_person', %s, pg_temp.room())$q$, v_type, v_tr, v_desk), '23514');
    PERFORM pg_temp.expect('K23 capacity zero',                format($q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id) VALUES (%s, %s, now() + interval '6 days', now() + interval '6 days 1 hour', 0, 'in_person', %s, pg_temp.room())$q$, v_type, v_tr, v_desk), '23514');
    PERFORM pg_temp.expect('K24 session led by non-trainer',   format($q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id) VALUES (%s, %s, now() + interval '6 days', now() + interval '6 days 1 hour', 10, 'in_person', %s, pg_temp.room())$q$, v_type, v_desk, v_desk), '23503');
    PERFORM pg_temp.expect('K25 session cancelled without who', format($q$UPDATE akoma.class_session SET status = 'cancelled' WHERE session_id = %s$q$, v_s), '23514');
    PERFORM pg_temp.expect('K26 booking without booker',       format('INSERT INTO akoma.booking (member_id, session_id) VALUES (%s, %s)', v_m2, v_s), '23514');
    PERFORM pg_temp.expect('K27 member books for someone else', format('INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id) VALUES (%s, %s, %s)', v_m2, v_s, v_m), '23514');
    PERFORM pg_temp.expect('K28 second active booking (booking 95 case)', format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)', v_m, v_s, v_desk), '23505');
    PERFORM pg_temp.expect('K29 booking cancelled without who', format($q$UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now() WHERE booking_id = %s$q$, v_bk), '23514');
    PERFORM pg_temp.expect('K30 booking for unknown member',   format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (-1, %s, %s)', v_s, v_desk), '23503');
    PERFORM pg_temp.expect('K31 note superseding another member''s note', format($q$INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id) VALUES (%s, 'goal', 'x', %s, %s)$q$, v_m2, v_desk, v_n2), '23503');
    PERFORM pg_temp.expect('K32 note superseded twice',         format($q$INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id) VALUES (%s, 'goal', 'x', %s, %s)$q$, v_m, v_desk, v_n1), '23505');
    PERFORM pg_temp.expect('K33 blank note',                    format($q$INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (%s, 'goal', '  ', %s)$q$, v_m2, v_desk), '23514');

    -- ---------- Referential actions ----------
    -- RESTRICT on parents without a delete guard (the FK itself refuses:
    -- 23001 restrict_violation on PostgreSQL 18, 23503 on 16/17 - both accepted)
    PERFORM pg_temp.expect('R1 delete staff who is a trainer (RESTRICT)', format('DELETE FROM akoma.staff WHERE staff_id = %s', v_tr), '23001|23503');
    PERFORM pg_temp.expect('R2 delete trainer with sessions (RESTRICT)',   format('DELETE FROM akoma.trainer WHERE trainer_id = %s', v_tr), '23001|23503');
    PERFORM pg_temp.expect('R3 delete plan with prices (RESTRICT)',        format('DELETE FROM akoma.membership_plan WHERE plan_id = %s', v_plan), '23001|23503');
    PERFORM pg_temp.expect('R4 delete class type with sessions (RESTRICT)', format('DELETE FROM akoma.class_type WHERE class_type_id = %s', v_type), '23001|23503');
    PERFORM pg_temp.expect('R5 delete staff who recorded history (RESTRICT)', format('DELETE FROM akoma.staff WHERE staff_id = %s', v_desk), '23001|23503');
    -- history tables: delete guard refuses first (AK009); RESTRICT FKs remain behind it
    PERFORM pg_temp.expect('R6 delete member (guard)',  format('DELETE FROM akoma.member WHERE member_id = %s', v_m), 'AK009');
    PERFORM pg_temp.expect('R7 delete session (guard)', format('DELETE FROM akoma.class_session WHERE session_id = %s', v_s), 'AK009');
    PERFORM pg_temp.expect('R8 delete booking (guard)', format('DELETE FROM akoma.booking WHERE booking_id = %s', v_bk), 'AK009');
    -- NO ACTION on the note chain: single superseded note refused, whole chain in one statement allowed
    PERFORM pg_temp.expect('R9 delete only the superseded note (NO ACTION)', format('DELETE FROM akoma_private.member_note WHERE note_id = %s', v_n1), '23503');
    DELETE FROM akoma_private.member_note WHERE member_id = v_m;
    RAISE NOTICE 'PASS R10: whole note chain removed in one statement (retention path)';
    -- an unused reference row CAN be deleted: RESTRICT protects only rows in use
    INSERT INTO akoma.class_type (name) VALUES ('V Unused type');
    DELETE FROM akoma.class_type WHERE name = 'V Unused type';
    RAISE NOTICE 'PASS R11: an unused class type was deleted (RESTRICT blocks only rows that are referenced)';
END
$$;

ROLLBACK;
