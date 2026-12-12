-- =====================================================================
-- Phase 9 · Activity 2 · PostgreSQL schema integrity
-- db/tests/system/02_schema_integrity.sql
--
-- Run ONLY against the throw-away database akoma_verify (built fresh by
-- db/tests/system/run_activity2.ps1). Everything runs in ONE transaction
-- that ends in ROLLBACK, so even akoma_verify is left as it was seeded.
--
-- Each test records: test id, requirement (VERIFICATION_REPORT.md §3),
-- what was expected, what actually happened, and a status:
--   PASS   actual = expected
--   FAIL   actual <> expected
--   REVIEW behaviour observed and recorded, but the expected outcome is a
--          business decision that has not been made yet
--   INFO   context only (not a test)
-- The script prints every row, a summary, and exits with an error if any
-- test FAILED (so the runner marks the step FAIL). Failures never stop the
-- remaining tests: each statement runs in its own savepoint.
--
-- Expected values come from the logical ERD (erd/logical_erd.drawio, M/O
-- column), MODEL.md and REQUIREMENTS.md - not from reading the DDL.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset footer off
\ir ../_room_helper.sql
BEGIN;

DO $$ BEGIN
    IF current_database() <> 'akoma_verify' THEN
        RAISE EXCEPTION 'Refusing to run in database "%": this test suite runs only in akoma_verify', current_database();
    END IF;
END $$;

-- ---------------------------------------------------------------------
-- Test harness
-- ---------------------------------------------------------------------
CREATE TEMP TABLE p9_id (k text PRIMARY KEY, v bigint NOT NULL);
CREATE TEMP TABLE p9_result (
    seq          int GENERATED ALWAYS AS IDENTITY,
    test_id      text NOT NULL,
    req          text NOT NULL,
    description  text NOT NULL,
    expected     text NOT NULL,
    actual       text NOT NULL,
    status       text NOT NULL CHECK (status IN ('PASS', 'FAIL', 'REVIEW', 'INFO'))
);

-- id of a fixture row created below
CREATE FUNCTION pg_temp.id(p_key text) RETURNS bigint LANGUAGE sql STABLE AS
$$ SELECT v FROM pg_temp.p9_id WHERE k = p_key $$;

CREATE FUNCTION pg_temp.rec(p_id text, p_req text, p_descr text, p_exp text, p_act text, p_status text)
RETURNS void LANGUAGE sql AS
$$ INSERT INTO pg_temp.p9_result (test_id, req, description, expected, actual, status)
   VALUES (p_id, p_req, p_descr, p_exp, left(p_act, 140), p_status) $$;

-- Statement must FAIL with SQLSTATE p_state ('*' = any error). Always undone.
-- p_constraint (optional): the named constraint that must be the one that fired,
-- so a test cannot pass because some OTHER rule happened to reject the row.
CREATE FUNCTION pg_temp.t_err(p_id text, p_req text, p_descr text, p_sql text, p_state text, p_constraint text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_state text; v_msg text; v_con text; v_exp text;
BEGIN
    v_exp := 'rejected [' || p_state || ']' || coalesce(' by ' || p_constraint, '');
    BEGIN
        EXECUTE p_sql;
        RAISE EXCEPTION 'statement was accepted' USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT, v_con = CONSTRAINT_NAME;
    END;
    IF v_state = 'P9ACC' THEN
        PERFORM pg_temp.rec(p_id, p_req, p_descr, v_exp, 'ACCEPTED (no error)', 'FAIL');
    -- p_state may list alternatives 'A|B' (RESTRICT: 23001 on PostgreSQL 18, 23503 on 16/17)
    ELSIF (v_state = ANY (string_to_array(p_state, '|')) OR p_state = '*')
      AND (p_constraint IS NULL OR v_con = p_constraint) THEN
        PERFORM pg_temp.rec(p_id, p_req, p_descr, v_exp, 'rejected [' || v_state || '] ' || v_msg, 'PASS');
    ELSE
        PERFORM pg_temp.rec(p_id, p_req, p_descr, v_exp,
                            'rejected [' || v_state || ']' || coalesce(' by ' || nullif(v_con, ''), '') || ' ' || v_msg, 'FAIL');
    END IF;
END $$;

-- Statement must SUCCEED. p_keep = false undoes it afterwards.
CREATE FUNCTION pg_temp.t_ok(p_id text, p_req text, p_descr text, p_sql text, p_keep boolean DEFAULT false)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE v_state text; v_msg text;
BEGIN
    BEGIN
        EXECUTE p_sql;
        IF NOT p_keep THEN
            RAISE EXCEPTION 'undo' USING ERRCODE = 'P9ACC';
        END IF;
        v_state := 'P9ACC';
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
    END;
    IF v_state = 'P9ACC' THEN
        PERFORM pg_temp.rec(p_id, p_req, p_descr, 'accepted', 'accepted', 'PASS');
    ELSE
        PERFORM pg_temp.rec(p_id, p_req, p_descr, 'accepted', 'rejected [' || v_state || '] ' || v_msg, 'FAIL');
    END IF;
END $$;

CREATE FUNCTION pg_temp.t_eq(p_id text, p_req text, p_descr text, p_actual text, p_expected text)
RETURNS void LANGUAGE sql AS
$$ SELECT pg_temp.rec(p_id, p_req, p_descr, p_expected, coalesce(p_actual, '<NULL>'),
                      CASE WHEN p_actual IS NOT DISTINCT FROM p_expected THEN 'PASS' ELSE 'FAIL' END) $$;

-- ---------------------------------------------------------------------
-- Fixtures (labelled "P9 ...", future dates, undone by the final ROLLBACK)
-- The acting user is a MANAGER, not the system identity, so the legacy-import
-- exemptions do not apply to any test.
-- ---------------------------------------------------------------------
DO $$
DECLARE v bigint; d date := current_date;
BEGIN
    PERFORM akoma.set_actor_staff((SELECT staff_id FROM akoma.staff WHERE role = 'system'));
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9 Manager', 'manager')     RETURNING staff_id INTO v; INSERT INTO p9_id VALUES ('mgr', v);
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9 Desk', 'front_desk')      RETURNING staff_id INTO v; INSERT INTO p9_id VALUES ('desk', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9 Trainer A', 'general')    RETURNING staff_id INTO v; INSERT INTO p9_id VALUES ('ta', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9 Trainer B', 'general')    RETURNING staff_id INTO v; INSERT INTO p9_id VALUES ('tb', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9 Trainer Off', 'general')  RETURNING staff_id INTO v; INSERT INTO p9_id VALUES ('toff', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9 Not A Trainer', 'general') RETURNING staff_id INTO v; INSERT INTO p9_id VALUES ('spare', v);
    INSERT INTO akoma.trainer (trainer_id) VALUES (pg_temp.id('ta')), (pg_temp.id('tb')), (pg_temp.id('toff'));
    UPDATE akoma.trainer SET is_active = false WHERE trainer_id = pg_temp.id('toff');

    INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('P9_PLAN', 'P9 plan', 'per month') RETURNING plan_id INTO v; INSERT INTO p9_id VALUES ('plan', v);
    INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('P9_MONEY', 'P9 money plan', 'per month') RETURNING plan_id INTO v; INSERT INTO p9_id VALUES ('plan2', v);
    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan'), 150.00, d, pg_temp.id('mgr'));
    INSERT INTO akoma.class_type (name) VALUES ('P9 Type') RETURNING class_type_id INTO v; INSERT INTO p9_id VALUES ('type', v);

    INSERT INTO akoma.member (full_name, email) VALUES ('P9 Member One',   'p9.m1@verify.test') RETURNING member_id INTO v; INSERT INTO p9_id VALUES ('m1', v);
    INSERT INTO akoma.member (full_name, email) VALUES ('P9 Member Two',   'p9.m2@verify.test') RETURNING member_id INTO v; INSERT INTO p9_id VALUES ('m2', v);
    INSERT INTO akoma.member (full_name, email) VALUES ('P9 Member Three', 'p9.m3@verify.test') RETURNING member_id INTO v; INSERT INTO p9_id VALUES ('m3', v);
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (pg_temp.id('m1'), pg_temp.id('plan'), d, pg_temp.id('mgr')) RETURNING period_id INTO v; INSERT INTO p9_id VALUES ('period1', v);
    -- 2026-12-12 (PLN-09 now a database rule, AK012): m2 is booked by many probes
    -- below, so m2 needs a plan too. m3 stays plan-less for the period tests (DB-09).
    -- Closed at d + 400 so the period tests below (DB-04g, DB-06b/c) can add m2's next period from d + 400
    -- without hitting ex_membership_period_no_overlap.
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id) VALUES (pg_temp.id('m2'), pg_temp.id('plan'), d, d + 400, pg_temp.id('mgr'));

    -- s1: capacity 2, one week ahead, 10:00-11:00 studio time, trainer A
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('ta'),
            ((d + 7) + time '10:00') AT TIME ZONE 'Africa/Accra', ((d + 7) + time '11:00') AT TIME ZONE 'Africa/Accra',
            2, 'in_person', pg_temp.id('mgr'), pg_temp.room()) RETURNING session_id INTO v; INSERT INTO p9_id VALUES ('s1', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m1'), pg_temp.id('s1'), pg_temp.id('desk')) RETURNING booking_id INTO v; INSERT INTO p9_id VALUES ('b1', v);
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (pg_temp.id('m1'), 'health', 'P9 note', pg_temp.id('mgr')) RETURNING note_id INTO v; INSERT INTO p9_id VALUES ('n1', v);
END $$;

-- =====================================================================
-- DB-02  All expected tables exist (VR-02)
-- =====================================================================
-- Improvement (20_attendance.sql): +2 tables, attendance and session_register. Was 11.
-- Rooms (AMB-01, 2026-12-12): +1 table, room. Was 13.
SELECT pg_temp.t_eq('DB-02a', 'VR-02', 'Exactly the 14 modelled tables exist in akoma / akoma_private (11 + attendance improvement + room)',
    (SELECT string_agg(n.nspname || '.' || c.relname, ', ' ORDER BY n.nspname, c.relname)
       FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname IN ('akoma', 'akoma_private') AND c.relkind IN ('r', 'p')),
    'akoma.attendance, akoma.audit_log, akoma.booking, akoma.class_session, akoma.class_type, akoma.member, akoma.membership_period, '
    'akoma.membership_plan, akoma.plan_price, akoma.room, akoma.session_register, akoma.staff, akoma.trainer, akoma_private.member_note');

-- =====================================================================
-- DB-03  Primary keys (VR-03)
-- =====================================================================
SELECT pg_temp.t_eq('DB-03a', 'VR-03', 'Every table has a primary key',
    (SELECT count(*)::text FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname IN ('akoma', 'akoma_private') AND c.relkind = 'r'
        AND NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = c.oid AND k.contype = 'p')) || ' tables without PK',
    '0 tables without PK');
SELECT pg_temp.t_err('DB-03b', 'VR-03', 'Duplicate PK value (forced with OVERRIDING SYSTEM VALUE) refused',
    $q$INSERT INTO akoma.class_type (class_type_id, name) OVERRIDING SYSTEM VALUE VALUES (pg_temp.id('type'), 'P9 duplicate key')$q$, '23505');
SELECT pg_temp.t_err('DB-03c', 'VR-03', 'Typing an identity value without override refused',
    $q$INSERT INTO akoma.member (member_id, full_name, email) VALUES (999999, 'P9 X', 'p9.x@verify.test')$q$, '428C9');
SELECT pg_temp.t_err('DB-03d', 'VR-03', 'Changing an existing primary key refused',
    $q$UPDATE akoma.class_type SET class_type_id = class_type_id + 1000000 WHERE class_type_id = pg_temp.id('type')$q$, '428C9');
SELECT pg_temp.t_err('DB-03e', 'VR-03', 'Same staff member registered as trainer twice refused',
    $q$INSERT INTO akoma.trainer (trainer_id) VALUES (pg_temp.id('ta'))$q$, '23505');
SELECT pg_temp.t_err('DB-03f', 'VR-03', 'NULL primary key refused (trainer)',
    $q$INSERT INTO akoma.trainer (trainer_id) VALUES (NULL)$q$, '23502');

-- =====================================================================
-- DB-04  Foreign keys enforce relationships (VR-04)
-- =====================================================================
-- Improvement: +5 foreign keys (attendance x3, session_register x2), all RESTRICT. Was 21.
-- Rooms (AMB-01): +1 (fk_class_session_room), RESTRICT. Was 26.
SELECT pg_temp.t_eq('DB-04a', 'VR-04', 'Foreign keys defined (MODEL sec. 6.2 / Phase 6 + attendance improvement)',
    (SELECT count(*)::text FROM pg_constraint k JOIN pg_namespace n ON n.oid = k.connamespace
      WHERE n.nspname IN ('akoma', 'akoma_private') AND k.contype = 'f'), '27');
SELECT pg_temp.t_eq('DB-04b', 'VR-04', 'All foreign keys VALIDATED (existing rows were checked too)',
    (SELECT count(*)::text FROM pg_constraint k JOIN pg_namespace n ON n.oid = k.connamespace
      WHERE n.nspname IN ('akoma', 'akoma_private') AND k.contype = 'f' AND NOT k.convalidated) || ' not validated', '0 not validated');

SELECT pg_temp.t_err('DB-04c', 'VR-04', 'Trainer for a staff id that does not exist',
    $q$INSERT INTO akoma.trainer (trainer_id) VALUES (-1)$q$, '23503');
SELECT pg_temp.t_err('DB-04d', 'VR-04', 'Price for a plan that does not exist',
    $q$INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (-1, 10, current_date + 50, pg_temp.id('mgr'))$q$, '23503');
SELECT pg_temp.t_err('DB-04e', 'VR-04', 'Price recorded by unknown staff',
    $q$INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan'), 10, current_date + 50, -1)$q$, '23503');
SELECT pg_temp.t_err('DB-04f', 'VR-04', 'Membership period for unknown member',
    $q$INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (-1, pg_temp.id('plan'), current_date, pg_temp.id('mgr'))$q$, '23503');
SELECT pg_temp.t_err('DB-04g', 'VR-04', 'Membership period on unknown plan',
    $q$INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (pg_temp.id('m2'), -1, current_date + 400, pg_temp.id('mgr'))$q$, '23503');
SELECT pg_temp.t_err('DB-04h', 'VR-04', 'Session of unknown class type',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (-1, pg_temp.id('tb'), now() + interval '8 days', now() + interval '8 days 1 hour', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room())$q$, '23503');
SELECT pg_temp.t_err('DB-04i', 'VR-04, BR-06', 'Session led by a staff member who is not a trainer',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('spare'), now() + interval '8 days', now() + interval '8 days 1 hour', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room())$q$, '23503', 'fk_class_session_trainer');
SELECT pg_temp.t_err('DB-04j', 'VR-04', 'Session created by unknown staff',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '8 days', now() + interval '8 days 1 hour', 5, 'in_person', -1, pg_temp.room())$q$, '23503');
SELECT pg_temp.t_err('DB-04k', 'VR-04, BR-07', 'Booking for unknown member',
    $q$INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (-1, pg_temp.id('s1'), pg_temp.id('desk'))$q$, '23503', 'fk_booking_member');
SELECT pg_temp.t_err('DB-04l', 'VR-04, BR-07', 'Booking for unknown session',
    $q$INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m2'), -1, pg_temp.id('desk'))$q$, '23503', 'fk_booking_session');
SELECT pg_temp.t_err('DB-04m', 'VR-04', 'Booking made by unknown staff',
    $q$INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m2'), pg_temp.id('s1'), -1)$q$, '23503');
SELECT pg_temp.t_err('DB-04n', 'VR-04', 'Note for unknown member',
    $q$INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (-1, 'goal', 'x', pg_temp.id('mgr'))$q$, '23503');
SELECT pg_temp.t_err('DB-04o', 'VR-04', 'Audit row naming unknown staff as actor',
    $q$INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id, new_values) VALUES ('staff', 1, 'insert', -1, '{}')$q$, '23503');
SELECT pg_temp.t_err('DB-04p', 'VR-04, BR-06', 'UPDATE that points a session at a non-trainer refused',
    $q$UPDATE akoma.class_session SET trainer_id = pg_temp.id('spare') WHERE session_id = pg_temp.id('s1')$q$, '23503', 'fk_class_session_trainer');

-- =====================================================================
-- DB-05  Referential actions behave as designed (VR-05)
--   Design (MODEL 6.2): history is never deleted -> every FK refuses deletion
--   of a referenced parent; no CASCADE, no SET NULL anywhere.
-- =====================================================================
SELECT pg_temp.t_eq('DB-05a', 'VR-05', 'ON DELETE actions (r = RESTRICT, a = NO ACTION; c/n/d must not appear)',
    (SELECT string_agg(t || ':' || c, ', ' ORDER BY t) FROM (
        SELECT k.confdeltype::text AS t, count(*) AS c FROM pg_constraint k JOIN pg_namespace n ON n.oid = k.connamespace
         WHERE n.nspname IN ('akoma', 'akoma_private') AND k.contype = 'f' GROUP BY 1) s),
    'a:1, r:26');   -- improvement: +5 RESTRICT (was r:20); rooms +1 (was r:25)
SELECT pg_temp.t_eq('DB-05b', 'VR-05', 'ON UPDATE actions',
    (SELECT string_agg(t || ':' || c, ', ' ORDER BY t) FROM (
        SELECT k.confupdtype::text AS t, count(*) AS c FROM pg_constraint k JOIN pg_namespace n ON n.oid = k.connamespace
         WHERE n.nspname IN ('akoma', 'akoma_private') AND k.contype = 'f' GROUP BY 1) s),
    'r:27');        -- improvement: +5 RESTRICT (was r:21); rooms +1 (was r:26)
SELECT pg_temp.t_err('DB-05c', 'VR-05', 'Delete staff referenced by sessions/bookings -> RESTRICT',
    $q$DELETE FROM akoma.staff WHERE staff_id = pg_temp.id('desk')$q$, '23001|23503');
SELECT pg_temp.t_err('DB-05d', 'VR-05', 'Delete plan referenced by a price/period -> RESTRICT',
    $q$DELETE FROM akoma.membership_plan WHERE plan_id = pg_temp.id('plan')$q$, '23001|23503');
SELECT pg_temp.t_err('DB-05e', 'VR-05', 'Delete class type referenced by a session -> RESTRICT',
    $q$DELETE FROM akoma.class_type WHERE class_type_id = pg_temp.id('type')$q$, '23001|23503');
SELECT pg_temp.t_err('DB-05f', 'VR-05', 'Delete trainer who leads a session -> RESTRICT',
    $q$DELETE FROM akoma.trainer WHERE trainer_id = pg_temp.id('ta')$q$, '23001|23503');
SELECT pg_temp.t_err('DB-05g', 'VR-05, BKG-08', 'Delete member -> refused by history guard first (anonymise instead)',
    $q$DELETE FROM akoma.member WHERE member_id = pg_temp.id('m1')$q$, 'AK009');
SELECT pg_temp.t_err('DB-05h', 'VR-05, BKG-08', 'Delete session -> refused by history guard (cancel instead)',
    $q$DELETE FROM akoma.class_session WHERE session_id = pg_temp.id('s1')$q$, 'AK009');
SELECT pg_temp.t_err('DB-05i', 'VR-05, BKG-01', 'Delete booking -> refused by history guard',
    $q$DELETE FROM akoma.booking WHERE booking_id = pg_temp.id('b1')$q$, 'AK009');
SELECT pg_temp.t_err('DB-05j', 'VR-05, PLN-04', 'Delete membership period -> refused by history guard',
    $q$DELETE FROM akoma.membership_period WHERE period_id = pg_temp.id('period1')$q$, 'AK009');
SELECT pg_temp.t_err('DB-05k', 'VR-05, PLN-07', 'Delete price -> refused by history guard',
    $q$DELETE FROM akoma.plan_price WHERE plan_id = pg_temp.id('plan')$q$, 'AK009');
SELECT pg_temp.t_ok('DB-05l', 'VR-05', 'VALID: delete a class type nothing refers to',
    $q$INSERT INTO akoma.class_type (name) VALUES ('P9 Unused type');
       DELETE FROM akoma.class_type WHERE name = 'P9 Unused type'$q$);
SELECT pg_temp.t_err('DB-05m', 'VR-05, NOTE-04', 'Delete a note that a later note supersedes -> NO ACTION (correction chain kept)',
    $q$INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id)
       VALUES (pg_temp.id('m1'), 'health', 'P9 correction', pg_temp.id('mgr'), pg_temp.id('n1'));
       DELETE FROM akoma_private.member_note WHERE note_id = pg_temp.id('n1')$q$, '23503', 'fk_member_note_supersedes_same_member');

-- D-01: the ONE session that may be deleted is a mistake that never became
-- history - scheduled, not started, never booked. Everything else: AK009.
-- Sessions 400-403 days ahead, trainer B, so they clash with no fixture.
SELECT pg_temp.t_ok('DB-05s1', 'VR-05, D-01', 'VALID: delete a future, never-booked, scheduled session (created by mistake); kept for DB-05s2',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 400) + time '10:00') AT TIME ZONE 'Africa/Accra',
               ((current_date + 400) + time '11:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room());
       DELETE FROM akoma.class_session WHERE trainer_id = pg_temp.id('tb')
          AND starts_at = ((current_date + 400) + time '10:00') AT TIME ZONE 'Africa/Accra'$q$, true);
SELECT pg_temp.t_eq('DB-05s2', 'AUD-01, D-01', 'The delete is audited: who (acting manager) and the old row',
    (SELECT count(*) || ' delete row(s), by ' || string_agg(s.full_name, ',') || ', old capacity ' || string_agg(l.old_values ->> 'capacity', ',')
       FROM akoma.audit_log l JOIN akoma.staff s ON s.staff_id = l.changed_by_staff_id
      WHERE l.entity_name = 'class_session' AND l.action = 'delete'
        AND (l.old_values ->> 'trainer_id')::bigint = pg_temp.id('tb')),
    '1 delete row(s), by P9 Manager, old capacity 5');
SELECT pg_temp.t_err('DB-05s3', 'VR-05, D-01', 'Delete a future session whose only booking was CANCELLED -> refused (the booking is history)',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 401) + time '10:00') AT TIME ZONE 'Africa/Accra',
               ((current_date + 401) + time '11:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room());
       INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id)
       SELECT pg_temp.id('m2'), session_id, pg_temp.id('desk') FROM akoma.class_session
        WHERE trainer_id = pg_temp.id('tb') AND starts_at = ((current_date + 401) + time '10:00') AT TIME ZONE 'Africa/Accra';
       UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = pg_temp.id('desk')
        WHERE member_id = pg_temp.id('m2') AND status = 'booked';
       DELETE FROM akoma.class_session WHERE trainer_id = pg_temp.id('tb')
          AND starts_at = ((current_date + 401) + time '10:00') AT TIME ZONE 'Africa/Accra'$q$, 'AK009');
SELECT pg_temp.t_err('DB-05s4', 'VR-05, D-01', 'Delete a future, never-booked session that was CANCELLED -> refused (cancelled is final)',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 402) + time '10:00') AT TIME ZONE 'Africa/Accra',
               ((current_date + 402) + time '11:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room());
       UPDATE akoma.class_session SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = pg_temp.id('mgr')
        WHERE trainer_id = pg_temp.id('tb') AND starts_at = ((current_date + 402) + time '10:00') AT TIME ZONE 'Africa/Accra';
       DELETE FROM akoma.class_session WHERE trainer_id = pg_temp.id('tb')
          AND starts_at = ((current_date + 402) + time '10:00') AT TIME ZONE 'Africa/Accra'$q$, 'AK009');
SELECT pg_temp.t_err('DB-05s5', 'VR-05, D-01, BQ1', 'Delete a PAST session nobody booked (the TEST FIXTURE empty session) -> refused (it is history for Q1)',
    $q$DELETE FROM akoma.class_session WHERE class_type_id =
         (SELECT class_type_id FROM akoma.class_type WHERE name = 'TEST FIXTURE - empty session')$q$, 'AK009');
SELECT pg_temp.t_ok('DB-05s6', 'D-01', 'VALID: the application role may delete a session created by mistake (narrow DELETE grant)',
    format($q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (%1$s, %2$s, ((current_date + 403) + time '10:00') AT TIME ZONE 'Africa/Accra',
               ((current_date + 403) + time '11:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', %3$s, pg_temp.room());
       SET LOCAL ROLE akoma_app_role;
       DELETE FROM akoma.class_session WHERE trainer_id = %2$s
          AND starts_at = ((current_date + 403) + time '10:00') AT TIME ZONE 'Africa/Accra';
       RESET ROLE$q$, pg_temp.id('type'), pg_temp.id('tb'), pg_temp.id('mgr')));

-- =====================================================================
-- DB-06  NOT NULL (VR-06)
-- a) Optional columns = exactly the "O" attributes of the logical ERD,
--    plus member.email (DEV-01: blank only when anonymised).
-- b) Every NOT NULL column, one at a time, set to NULL in an otherwise valid
--    row. Expected: rejected 23502, or the database supplies the value
--    itself (e.g. booked_at / recorded_at stamped by a trigger). Each
--    attempt is undone. A control insert proves each template row is valid.
-- =====================================================================
SELECT pg_temp.t_eq('DB-06a', 'VR-06', 'Nullable columns = logical ERD optional (O) attributes + member.email (DEV-01)',
    (SELECT string_agg(c.relname || '.' || a.attname, ', ' ORDER BY c.relname, a.attname)
       FROM pg_attribute a JOIN pg_class c ON c.oid = a.attrelid JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE n.nspname IN ('akoma', 'akoma_private') AND c.relkind = 'r' AND a.attnum > 0 AND NOT a.attisdropped AND NOT a.attnotnull),
    'attendance.void_reason, attendance.voided_at, attendance.voided_by_staff_id, '   -- improvement: optional until a check-in is voided
    'audit_log.changed_by_member_id, audit_log.changed_by_staff_id, audit_log.new_values, audit_log.old_values, '
    'audit_log.session_login, '   -- evaluation issue 10 (2026-12-12): NULL on rows written before db/dev_changes/012
    'booking.booked_by_member_id, booking.booked_by_staff_id, booking.cancelled_at, booking.cancelled_by_member_id, '
    'booking.cancelled_by_staff_id, booking.legacy_booking_id, '
    'class_session.cancelled_at, class_session.cancelled_by_staff_id, class_session.join_details, class_session.room_id, '   -- room_id: AMB-01, NULL for virtual and migrated sessions (AK014 for new in-person ones)
    'class_type.default_capacity, class_type.default_duration_minutes, class_type.description, '
    'member.email, member.phone, member_note.supersedes_note_id, membership_period.end_date, '
    'staff.db_login');   -- D-03 (evaluation of the fixes, 2026-12-12): only staff with their own login have one

DO $$
DECLARE
    v_tpl   jsonb;
    v_tab   record;
    v_col   record;
    v_cols  text;
    v_vals  text;
    v_state text;
    v_msg   text;
    v_n     int;
BEGIN
    v_tpl := jsonb_build_object(
      'akoma.staff', jsonb_build_object('full_name', 'P9 NN', 'role', 'general', 'is_active', 'true', 'created_at', now()::text),
      'akoma.trainer', jsonb_build_object('trainer_id', pg_temp.id('spare')::text, 'is_active', 'true'),
      'akoma.member', jsonb_build_object('full_name', 'P9 NN', 'email', 'p9.nn@verify.test', 'status', 'active', 'created_at', now()::text),
      'akoma.membership_plan', jsonb_build_object('plan_code', 'P9_NN', 'plan_name', 'P9 NN', 'billing_unit', 'per month', 'is_active', 'true'),
      'akoma.plan_price', jsonb_build_object('plan_id', pg_temp.id('plan')::text, 'amount_ghs', '10.00', 'effective_from', (current_date + 40)::text,
                                             'recorded_by_staff_id', pg_temp.id('mgr')::text, 'recorded_at', now()::text),
      'akoma.membership_period', jsonb_build_object('member_id', pg_temp.id('m2')::text, 'plan_id', pg_temp.id('plan')::text, 'start_date', (current_date + 400)::text,
                                             'recorded_by_staff_id', pg_temp.id('mgr')::text, 'recorded_at', now()::text),
      'akoma.class_type', jsonb_build_object('name', 'P9 NN type'),
      'akoma.room', jsonb_build_object('name', 'P9 NN room', 'is_active', 'true'),
      'akoma.class_session', jsonb_build_object('class_type_id', pg_temp.id('type')::text, 'trainer_id', pg_temp.id('tb')::text,
                                             'starts_at', (now() + interval '20 days')::text, 'ends_at', (now() + interval '20 days 1 hour')::text,
                                             'capacity', '5', 'delivery_mode', 'in_person', 'status', 'scheduled', 'room_id', pg_temp.room()::text,
                                             'created_by_staff_id', pg_temp.id('mgr')::text, 'created_at', now()::text),
      'akoma.booking', jsonb_build_object('member_id', pg_temp.id('m2')::text, 'session_id', pg_temp.id('s1')::text, 'booked_at', now()::text,
                                             'booked_by_staff_id', pg_temp.id('desk')::text, 'status', 'booked'),
      'akoma.audit_log', jsonb_build_object('entity_name', 'staff', 'record_id', '1', 'action', 'insert', 'changed_at', now()::text,
                                             'changed_by_staff_id', pg_temp.id('mgr')::text, 'new_values', '{}'),
      'akoma_private.member_note', jsonb_build_object('member_id', pg_temp.id('m1')::text, 'category', 'goal', 'content', 'P9 NN',
                                             'written_by_staff_id', pg_temp.id('mgr')::text, 'written_at', now()::text));

    FOR v_tab IN SELECT key AS tab, value AS row FROM jsonb_each(v_tpl) ORDER BY key LOOP
        -- control: the template itself must be accepted
        SELECT string_agg(quote_ident(key), ', '), string_agg(quote_literal(value), ', ')
          INTO v_cols, v_vals FROM jsonb_each_text(v_tab.row);
        BEGIN
            EXECUTE format('INSERT INTO %s (%s) VALUES (%s)', v_tab.tab, v_cols, v_vals);
            RAISE EXCEPTION 'undo' USING ERRCODE = 'P9ACC';
        EXCEPTION WHEN OTHERS THEN
            GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
        END;
        PERFORM pg_temp.rec('DB-06b', 'VR-06', 'Control: valid template row for ' || v_tab.tab, 'accepted',
                            CASE WHEN v_state = 'P9ACC' THEN 'accepted' ELSE '[' || v_state || '] ' || v_msg END,
                            CASE WHEN v_state = 'P9ACC' THEN 'PASS' ELSE 'FAIL' END);

        v_n := 0;
        FOR v_col IN
            SELECT a.attname::text AS col
              FROM pg_attribute a
             WHERE a.attrelid = v_tab.tab::regclass AND a.attnum > 0 AND NOT a.attisdropped
               AND a.attnotnull AND a.attidentity = ''
             ORDER BY a.attnum
        LOOP
            v_n := v_n + 1;
            IF NOT v_tab.row ? v_col.col THEN
                PERFORM pg_temp.rec('DB-06c', 'VR-06', v_tab.tab || '.' || v_col.col || ' = NULL', 'rejected [23502]',
                                    'column not in test template (unexpected NOT NULL column)', 'FAIL');
                CONTINUE;
            END IF;
            SELECT string_agg(quote_ident(key), ', '),
                   string_agg(CASE WHEN key = v_col.col THEN 'NULL' ELSE quote_literal(value) END, ', ')
              INTO v_cols, v_vals FROM jsonb_each_text(v_tab.row);
            BEGIN
                EXECUTE format('INSERT INTO %s (%s) VALUES (%s) RETURNING (%I)::text', v_tab.tab, v_cols, v_vals, v_col.col) INTO v_msg;
                RAISE EXCEPTION '%', coalesce(v_msg, '<NULL>') USING ERRCODE = 'P9ACC';
            EXCEPTION WHEN OTHERS THEN
                GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            END;
            IF v_state = '23502' THEN
                PERFORM pg_temp.rec('DB-06c', 'VR-06', v_tab.tab || '.' || v_col.col || ' = NULL', 'rejected [23502] or DB supplies value',
                                    'rejected [23502]', 'PASS');
            ELSIF v_state = 'P9ACC' AND v_msg <> '<NULL>' THEN
                PERFORM pg_temp.rec('DB-06c', 'VR-06', v_tab.tab || '.' || v_col.col || ' = NULL', 'rejected [23502] or DB supplies value',
                                    'accepted; database stored ' || v_msg, 'PASS');
            ELSE
                PERFORM pg_temp.rec('DB-06c', 'VR-06', v_tab.tab || '.' || v_col.col || ' = NULL', 'rejected [23502] or DB supplies value',
                                    CASE WHEN v_state = 'P9ACC' THEN 'ACCEPTED with NULL stored' ELSE '[' || v_state || '] ' || v_msg END, 'FAIL');
            END IF;
        END LOOP;
        PERFORM pg_temp.rec('DB-06d', 'VR-06', 'NOT NULL columns tested in ' || v_tab.tab, '>= 1', v_n::text,
                            CASE WHEN v_n >= 1 THEN 'PASS' ELSE 'FAIL' END);
    END LOOP;
END $$;

-- =====================================================================
-- DB-07  UNIQUE rejects duplicates (VR-07)
-- =====================================================================
SELECT pg_temp.t_err('DB-07a', 'VR-07, FR-01', 'Duplicate member email',
    $q$INSERT INTO akoma.member (full_name, email) VALUES ('P9 Dup', 'p9.m1@verify.test')$q$, '23505', 'uq_member_email');
SELECT pg_temp.t_err('DB-07b', 'VR-07, FR-01', 'Same email in different case (DQ-01) -> refused, must be lower case',
    $q$INSERT INTO akoma.member (full_name, email) VALUES ('P9 Dup', 'P9.M1@verify.test')$q$, '23514', 'ck_member_email_normalised');
SELECT pg_temp.t_err('DB-07c', 'VR-07, FR-01', 'Same email with surrounding spaces -> refused (normalised and format checks both forbid it)',
    $q$INSERT INTO akoma.member (full_name, email) VALUES ('P9 Dup', ' p9.m1@verify.test ')$q$, '23514');
SELECT pg_temp.t_err('DB-07d', 'VR-07', 'Duplicate plan code',
    $q$INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('P9_PLAN', 'x', 'per month')$q$, '23505', 'uq_membership_plan_code');
SELECT pg_temp.t_err('DB-07e', 'VR-07', 'Class type name repeated in another case / with spaces',
    $q$INSERT INTO akoma.class_type (name) VALUES ('  p9 TYPE ')$q$, '23505', 'uq_class_type_name_ci');
SELECT pg_temp.t_err('DB-07f', 'VR-07, PLN-07', 'Two prices for one plan on the same day',
    $q$INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan'), 160.00, current_date, pg_temp.id('mgr'))$q$, '23505', 'uq_plan_price_plan_effective_from');
SELECT pg_temp.t_err('DB-07g', 'VR-07', 'Re-using a migrated CSV booking id',
    $q$INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, legacy_booking_id)
       VALUES (pg_temp.id('m2'), pg_temp.id('s1'), pg_temp.id('desk'), (SELECT min(legacy_booking_id) FROM akoma.booking))$q$, '23505', 'uq_booking_legacy_booking_id');
SELECT pg_temp.t_err('DB-07h', 'VR-07, BR-08', 'Second ACTIVE booking, same member + same session (booking 95 case)',
    $q$INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m1'), pg_temp.id('s1'), pg_temp.id('desk'))$q$, '23505', 'uq_booking_one_active_per_member_session');
SELECT pg_temp.t_ok('DB-07i', 'VR-07, BR-08', 'VALID: after cancelling, the same member can book the same session again',
    $q$UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = pg_temp.id('desk') WHERE booking_id = pg_temp.id('b1');
       INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m1'), pg_temp.id('s1'), pg_temp.id('desk'))$q$);
SELECT pg_temp.t_err('DB-07j', 'VR-07', 'Second "Legacy import" system identity',
    $q$INSERT INTO akoma.staff (full_name, role) VALUES ('P9 System 2', 'system')$q$, '23505', 'uq_staff_single_system_row');

-- =====================================================================
-- DB-08  CHECK constraints: valid boundary accepted, invalid rejected (VR-08)
-- =====================================================================
SELECT pg_temp.t_eq('DB-08a', 'VR-08', 'All CHECK constraints VALIDATED',
    (SELECT count(*)::text FROM pg_constraint k JOIN pg_namespace n ON n.oid = k.connamespace
      WHERE n.nspname IN ('akoma', 'akoma_private') AND k.contype = 'c' AND NOT k.convalidated) || ' not validated', '0 not validated');

-- capacity (BR-09, CAP-05)
SELECT pg_temp.t_ok ('DB-08b', 'VR-08, BR-09', 'Capacity 1 (lowest valid)',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '9 days', now() + interval '9 days 1 hour', 1, 'in_person', pg_temp.id('mgr'), pg_temp.room())$q$);
SELECT pg_temp.t_err('DB-08c', 'VR-08, BR-09', 'Capacity 0',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '9 days', now() + interval '9 days 1 hour', 0, 'in_person', pg_temp.id('mgr'), pg_temp.room())$q$, '23514', 'ck_class_session_capacity_positive');
SELECT pg_temp.t_err('DB-08d', 'VR-08, BR-09', 'Capacity -1',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '9 days', now() + interval '9 days 1 hour', -1, 'in_person', pg_temp.id('mgr'), pg_temp.room())$q$, '23514', 'ck_class_session_capacity_positive');
-- price (PLN-08)
SELECT pg_temp.t_ok ('DB-08e', 'VR-08, PLN-08', 'Price 0.01 (lowest valid)',
    $q$INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan'), 0.01, current_date + 60, pg_temp.id('mgr'))$q$);
SELECT pg_temp.t_err('DB-08f', 'VR-08, PLN-08', 'Price 0.00',
    $q$INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan'), 0, current_date + 60, pg_temp.id('mgr'))$q$, '23514', 'ck_plan_price_amount_positive');
SELECT pg_temp.t_err('DB-08g', 'VR-08, PLN-08', 'Price -5.00',
    $q$INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan'), -5, current_date + 60, pg_temp.id('mgr'))$q$, '23514', 'ck_plan_price_amount_positive');
-- class type defaults
SELECT pg_temp.t_ok ('DB-08h', 'VR-08', 'Class type duration 600 min (highest valid)',
    $q$INSERT INTO akoma.class_type (name, default_duration_minutes) VALUES ('P9 Long', 600)$q$);
SELECT pg_temp.t_err('DB-08i', 'VR-08', 'Class type duration 601 min',
    $q$INSERT INTO akoma.class_type (name, default_duration_minutes) VALUES ('P9 Long', 601)$q$, '23514', 'ck_class_type_default_duration');
SELECT pg_temp.t_err('DB-08j', 'VR-08', 'Class type default capacity 0',
    $q$INSERT INTO akoma.class_type (name, default_capacity) VALUES ('P9 Zero', 0)$q$, '23514', 'ck_class_type_default_capacity');
-- contact details
SELECT pg_temp.t_ok ('DB-08k', 'VR-08', 'Phone +233244000000 (international form)',
    $q$INSERT INTO akoma.member (full_name, email, phone) VALUES ('P9 Phone', 'p9.phone@verify.test', '+233244000000')$q$);
SELECT pg_temp.t_err('DB-08l', 'VR-08', 'Phone with spaces',
    $q$INSERT INTO akoma.member (full_name, email, phone) VALUES ('P9 Phone', 'p9.phone@verify.test', '024 400 0000')$q$, '23514', 'ck_member_phone_format');
SELECT pg_temp.t_err('DB-08m', 'VR-08', 'Phone with 6 digits',
    $q$INSERT INTO akoma.member (full_name, email, phone) VALUES ('P9 Phone', 'p9.phone@verify.test', '123456')$q$, '23514', 'ck_member_phone_format');
SELECT pg_temp.t_err('DB-08n', 'VR-08', 'Email without a domain dot',
    $q$INSERT INTO akoma.member (full_name, email) VALUES ('P9 Mail', 'p9@verify')$q$, '23514', 'ck_member_email_format');
SELECT pg_temp.t_err('DB-08o', 'VR-08', 'Blank member name',
    $q$INSERT INTO akoma.member (full_name, email) VALUES ('   ', 'p9.blank@verify.test')$q$, '23514', 'ck_member_full_name_not_blank');
SELECT pg_temp.t_err('DB-08p', 'VR-08, AMB-26', 'Anonymised member still holding an email',
    $q$INSERT INTO akoma.member (full_name, email, status) VALUES ('Anonymised member', 'p9.anon@verify.test', 'anonymised')$q$, '23514', 'ck_member_anonymised_has_no_contact');
-- allowed values
SELECT pg_temp.t_err('DB-08q', 'VR-08', 'Member status "left" (derived, not stored)',
    $q$INSERT INTO akoma.member (full_name, email, status) VALUES ('P9 Left', 'p9.left@verify.test', 'left')$q$, '23514', 'ck_member_status');
SELECT pg_temp.t_err('DB-08r', 'VR-08', 'Staff role "trainer" (MODEL 12.3 fix 1)',
    $q$INSERT INTO akoma.staff (full_name, role) VALUES ('P9 Role', 'trainer')$q$, '23514', 'ck_staff_role');
SELECT pg_temp.t_err('DB-08s', 'VR-08', 'Plan code in lower case',
    $q$INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('p9_lower', 'x', 'per month')$q$, '23514', 'ck_membership_plan_code_format');
SELECT pg_temp.t_err('DB-08t', 'VR-08', 'Delivery mode "hybrid"',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '9 days', now() + interval '9 days 1 hour', 5, 'hybrid', pg_temp.id('mgr'))$q$, '23514', 'ck_class_session_delivery_mode');
SELECT pg_temp.t_err('DB-08u', 'VR-08', 'Booking status "attended" (not modelled, D-B) - violates ck_booking_status AND the cancellation-consistency check; either may report',
    $q$INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, status) VALUES (pg_temp.id('m2'), pg_temp.id('s1'), pg_temp.id('desk'), 'attended')$q$, '23514');
SELECT pg_temp.t_err('DB-08v', 'VR-08', 'Note category "medical"',
    $q$INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (pg_temp.id('m1'), 'medical', 'x', pg_temp.id('mgr'))$q$, '23514', 'ck_member_note_category');
-- rules across columns of one row
SELECT pg_temp.t_err('DB-08w', 'VR-08, SCH-03', 'Session that ends when it starts',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '9 days', now() + interval '9 days', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room())$q$, '23514', 'ck_class_session_ends_after_starts');
SELECT pg_temp.t_err('DB-08x', 'VR-08, VIR-04', 'Virtual session without join details',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '9 days', now() + interval '9 days 1 hour', 5, 'virtual', pg_temp.id('mgr'))$q$, '23514', 'ck_class_session_join_details_match_mode');
SELECT pg_temp.t_err('DB-08y', 'VR-08, VIR-04', 'Virtual session with blank join details',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '9 days', now() + interval '9 days 1 hour', 5, 'virtual', '   ', pg_temp.id('mgr'))$q$, '23514', 'ck_class_session_join_details_not_blank');
SELECT pg_temp.t_err('DB-08z', 'VR-08, VIR-04', 'In-person session with join details',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '9 days', now() + interval '9 days 1 hour', 5, 'in_person', 'https://x.test', pg_temp.id('mgr'), pg_temp.room())$q$, '23514', 'ck_class_session_join_details_match_mode');
SELECT pg_temp.t_err('DB-08aa', 'VR-08', 'Cancelled session without who cancelled it',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, status, cancelled_at, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '9 days', now() + interval '9 days 1 hour', 5, 'in_person', 'cancelled', now(), pg_temp.id('mgr'), pg_temp.room())$q$, '23514', 'ck_class_session_cancellation_consistent');
SELECT pg_temp.t_err('DB-08ab', 'VR-08, AMB-30', 'Booking with two bookers (staff AND member)',
    $q$INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, booked_by_member_id) VALUES (pg_temp.id('m2'), pg_temp.id('s1'), pg_temp.id('desk'), pg_temp.id('m2'))$q$, '23514', 'ck_booking_exactly_one_booker');
-- Activity 9 (OBS-16 fix): only the legacy import may now insert a booking that is
-- already cancelled (everyone else gets AK003 first - retested in 09_defect_retests.sql,
-- R16-c). So this probe goes through the legacy import (administrator + system identity),
-- which is the only path on which the constraint can still be reached.
SELECT pg_temp.t_err('DB-08ac', 'VR-08', 'Booking cancelled before it was made (legacy-import path)',
    $q$INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, status, cancelled_at, cancelled_by_staff_id)
       VALUES (pg_temp.id('m2'), pg_temp.id('s1'), (SELECT staff_id FROM akoma.staff WHERE role = 'system'), 'cancelled', now() - interval '1 day',
               (SELECT staff_id FROM akoma.staff WHERE role = 'system'))$q$, '23514', 'ck_booking_cancelled_after_booked');
SELECT pg_temp.t_err('DB-08ad', 'VR-08, PLN-01', 'Membership period that ends on its start date',
    $q$INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
       VALUES (pg_temp.id('m2'), pg_temp.id('plan'), current_date, current_date, pg_temp.id('mgr'))$q$, '23514', 'ck_membership_period_end_after_start');
SELECT pg_temp.t_err('DB-08ae', 'VR-08, AUD-08', 'Audit row with no actor',
    $q$INSERT INTO akoma.audit_log (entity_name, record_id, action, new_values) VALUES ('staff', 1, 'insert', '{}')$q$, '23514', 'ck_audit_log_exactly_one_actor');

-- =====================================================================
-- DB-09  Dates and timestamps (VR-09)
-- =====================================================================
SELECT pg_temp.t_eq('DB-09a', 'VR-09, AMB-08', 'Database default time zone is studio time',
    (SELECT CASE WHEN EXISTS (SELECT 1 FROM pg_db_role_setting s
                               WHERE s.setdatabase = (SELECT oid FROM pg_database WHERE datname = current_database())
                                 AND s.setrole = 0 AND 'TimeZone=Africa/Accra' = ANY (s.setconfig))
                 THEN 'TimeZone=Africa/Accra' ELSE 'not set' END),
    'TimeZone=Africa/Accra');
SELECT pg_temp.t_eq('DB-09b', 'VR-09', 'No "timestamp without time zone" columns (every instant is absolute)',
    (SELECT count(*)::text FROM information_schema.columns
      WHERE table_schema IN ('akoma', 'akoma_private') AND data_type = 'timestamp without time zone'), '0');
SELECT pg_temp.t_err('DB-09c', 'VR-09', 'Impossible date 2025-02-30 refused',
    $q$INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (pg_temp.id('m2'), pg_temp.id('plan'), '2025-02-30', pg_temp.id('mgr'))$q$, '22008');
-- half-open periods [start, end)
SELECT pg_temp.t_ok ('DB-09d', 'VR-09, PLN-01', 'VALID: one-day period [d, d+1)',
    $q$INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
       VALUES (pg_temp.id('m3'), pg_temp.id('plan'), current_date, current_date + 1, pg_temp.id('mgr'))$q$);
SELECT pg_temp.t_ok ('DB-09e', 'VR-09, PLN-02', 'VALID: adjacent periods [d, d+10) then [d+10, open) - change day belongs to the new plan',
    $q$INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
       VALUES (pg_temp.id('m3'), pg_temp.id('plan'), current_date, current_date + 10, pg_temp.id('mgr'));
       INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
       VALUES (pg_temp.id('m3'), pg_temp.id('plan2'), current_date + 10, pg_temp.id('mgr'))$q$);
SELECT pg_temp.t_err('DB-09f', 'VR-09, BR-10', 'Periods overlapping by ONE day refused',
    $q$INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
       VALUES (pg_temp.id('m3'), pg_temp.id('plan'), current_date, current_date + 10, pg_temp.id('mgr'));
       INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
       VALUES (pg_temp.id('m3'), pg_temp.id('plan2'), current_date + 9, pg_temp.id('mgr'))$q$, '23P01', 'ex_membership_period_no_overlap');
-- trainer schedule [starts_at, ends_at)  (BR-13, SCH-02, rubric "tutor booked twice")
SELECT pg_temp.t_ok ('DB-09g', 'VR-12', 'VALID: same trainer back-to-back 10:00-11:00 and 11:00-12:00',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id) VALUES
       (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 30) + time '10:00') AT TIME ZONE 'Africa/Accra', ((current_date + 30) + time '11:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room()),
       (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 30) + time '11:00') AT TIME ZONE 'Africa/Accra', ((current_date + 30) + time '12:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room())$q$);
SELECT pg_temp.t_err('DB-09h', 'VR-12', 'Same trainer, sessions overlapping by ONE minute',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id) VALUES
       (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 30) + time '10:00') AT TIME ZONE 'Africa/Accra', ((current_date + 30) + time '11:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room()),
       (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 30) + time '10:59') AT TIME ZONE 'Africa/Accra', ((current_date + 30) + time '12:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room())$q$, '23P01', 'ex_class_session_trainer_no_overlap');
SELECT pg_temp.t_err('DB-09i', 'VR-12, VIR-01', 'Same trainer, in-person and VIRTUAL at overlapping times',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id, room_id) VALUES
       (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 30) + time '10:00') AT TIME ZONE 'Africa/Accra', ((current_date + 30) + time '11:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', NULL, pg_temp.id('mgr'), pg_temp.room()),
       (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 30) + time '10:30') AT TIME ZONE 'Africa/Accra', ((current_date + 30) + time '11:30') AT TIME ZONE 'Africa/Accra', 30, 'virtual', 'https://meet.verify.test/p9', pg_temp.id('mgr'), NULL)$q$, '23P01', 'ex_class_session_trainer_no_overlap');
SELECT pg_temp.t_ok ('DB-09j', 'VR-12', 'VALID: a CANCELLED session may overlap a scheduled one (no longer occupies the trainer)',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, status, cancelled_at, cancelled_by_staff_id, created_by_staff_id, room_id) VALUES
       (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 30) + time '10:00') AT TIME ZONE 'Africa/Accra', ((current_date + 30) + time '11:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', 'scheduled', NULL, NULL, pg_temp.id('mgr'), pg_temp.room()),
       (pg_temp.id('type'), pg_temp.id('tb'), ((current_date + 30) + time '10:00') AT TIME ZONE 'Africa/Accra', ((current_date + 30) + time '11:00') AT TIME ZONE 'Africa/Accra', 5, 'in_person', 'cancelled', now(), pg_temp.id('mgr'), pg_temp.id('mgr'), pg_temp.room())$q$);
-- times stamped by the database (IMP-03)
DO $$
DECLARE v_at timestamptz;
BEGIN
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, booked_at)
    VALUES (pg_temp.id('m2'), pg_temp.id('s1'), pg_temp.id('desk'), '2020-01-01 00:00+00') RETURNING booked_at INTO v_at;
    PERFORM pg_temp.t_eq('DB-09k', 'VR-09, IMP-03', 'Client-supplied booked_at 2020-01-01 replaced by the database clock',
                         CASE WHEN v_at = now() THEN 'database now()' ELSE v_at::text END, 'database now()');
    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id, recorded_at)
    VALUES (pg_temp.id('plan'), 170.00, current_date + 70, pg_temp.id('mgr'), '2020-01-01 00:00+00') RETURNING recorded_at INTO v_at;
    PERFORM pg_temp.t_eq('DB-09l', 'VR-09, IMP-03', 'Client-supplied price recorded_at 2020-01-01 replaced by the database clock',
                         CASE WHEN v_at = now() THEN 'database now()' ELSE v_at::text END, 'database now()');
END $$;
SELECT pg_temp.t_err('DB-09m', 'VR-09, AMB-38', 'Back-dated price (yesterday) by ordinary staff refused',
    $q$INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan'), 180.00, current_date - 1, pg_temp.id('mgr'))$q$, '*');
-- time zones: one instant, two calendar dates (OBS-09)
SELECT pg_temp.t_eq('DB-09n', 'VR-09, OBS-09', 'Instant 2025-02-28 23:30 UTC is 2025-02-28 in studio time (Accra)',
    ((timestamptz '2025-02-28 23:30+00') AT TIME ZONE 'Africa/Accra')::date::text, '2025-02-28');
SET LOCAL TIME ZONE 'Africa/Lagos';   -- UTC+1, stands in for any session zone that differs from the studio's
SELECT pg_temp.rec('DB-09o', 'VR-09, OBS-09',
    'Same instant cast with ::date in a UTC+1 session (what Q4 does with booked_at::date)',
    'differs from 2025-02-28 -> ::date depends on the CLIENT session time zone',
    (timestamptz '2025-02-28 23:30+00')::date::text,
    CASE WHEN (timestamptz '2025-02-28 23:30+00')::date = date '2025-03-01' THEN 'INFO' ELSE 'FAIL' END);
SET LOCAL TIME ZONE 'Africa/Accra';
SELECT pg_temp.rec('DB-09p', 'VR-09, OBS-09', 'Current UTC offsets: studio vs Java JVM zone (context only)',
    'both UTC+0 hides OBS-09',
    'Africa/Accra ' || to_char(now() AT TIME ZONE 'Africa/Accra' - now() AT TIME ZONE 'UTC', 'HH24:MI')
      || ' / Africa/Casablanca ' || to_char(now() AT TIME ZONE 'Africa/Casablanca' - now() AT TIME ZONE 'UTC', 'HH24:MI'),
    'INFO');

-- =====================================================================
-- DB-10  Money stored accurately (VR-10)
-- =====================================================================
SELECT pg_temp.t_eq('DB-10a', 'VR-10', 'Price column type is exact decimal, 2 places',
    (SELECT format_type(a.atttypid, a.atttypmod) FROM pg_attribute a WHERE a.attrelid = 'akoma.plan_price'::regclass AND a.attname = 'amount_ghs'),
    'numeric(10,2)');
DO $$
DECLARE v_sum text; v_stored text;
BEGIN
    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES
        (pg_temp.id('plan2'), 0.10, current_date + 1, pg_temp.id('mgr')),
        (pg_temp.id('plan2'), 0.20, current_date + 2, pg_temp.id('mgr'));
    SELECT sum(amount_ghs)::text INTO v_sum FROM akoma.plan_price WHERE plan_id = pg_temp.id('plan2');
    PERFORM pg_temp.t_eq('DB-10b', 'VR-10', 'Stored 0.10 + 0.20 adds up to exactly 0.30 (binary floats give 0.30000000000000004)', v_sum, '0.30');

    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
    VALUES (pg_temp.id('plan2'), 99999999.99, current_date + 3, pg_temp.id('mgr')) RETURNING amount_ghs::text INTO v_stored;
    PERFORM pg_temp.t_eq('DB-10c', 'VR-10', 'Largest value 99,999,999.99 stored unchanged', v_stored, '99999999.99');

    INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
    VALUES (pg_temp.id('plan2'), 150.005, current_date + 4, pg_temp.id('mgr')) RETURNING amount_ghs::text INTO v_stored;
    -- Decision 2026-12-12: round half-up to the pesewa (documented in 06_plan_price.sql)
    PERFORM pg_temp.rec('DB-10d', 'VR-10, OBS-10', 'Input with 3 decimals (150.005) is rounded half-up (decided)',
        'stored as 150.01', 'stored as ' || v_stored, CASE WHEN v_stored = '150.01' THEN 'PASS' ELSE 'FAIL' END);
END $$;
SELECT pg_temp.t_err('DB-10e', 'VR-10', 'Amount too large (100,000,000.00) refused, not truncated',
    $q$INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan2'), 100000000.00, current_date + 5, pg_temp.id('mgr'))$q$, '22003');
SELECT pg_temp.t_err('DB-10f', 'VR-10', 'Non-numeric amount refused',
    $q$INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan2'), 'GHS 150', current_date + 5, pg_temp.id('mgr'))$q$, '22P02');

-- =====================================================================
-- DB-11  Every session is led by an ACTIVE trainer (VR-11, BR-06, OBS-08)
-- =====================================================================
SELECT pg_temp.t_ok ('DB-11a', 'VR-11, BR-06', 'VALID: active trainer leads a new session',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('ta'), now() + interval '12 days', now() + interval '12 days 1 hour', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room())$q$);
SELECT pg_temp.t_err('DB-11b', 'VR-11, BR-06', 'INACTIVE trainer scheduled for a new session (expected: refused)',
    $q$INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
       VALUES (pg_temp.id('type'), pg_temp.id('toff'), now() + interval '12 days', now() + interval '12 days 1 hour', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room())$q$, '*');

-- =====================================================================
-- Results
-- =====================================================================
\echo
\echo '==================== Phase 9 Activity 2 - results ===================='
SELECT test_id, req, status, left(description, 70) AS description, left(expected, 45) AS expected, left(actual, 80) AS actual
FROM p9_result ORDER BY seq;
\echo
\echo '---- Full detail of every row that is not PASS ----'
\x on
SELECT test_id, req, status, description, expected, actual FROM p9_result WHERE status <> 'PASS' ORDER BY seq;
\x off
\echo
SELECT status, count(*) AS tests FROM p9_result GROUP BY status ORDER BY status;

DO $$
DECLARE v_fail int := (SELECT count(*) FROM p9_result WHERE status = 'FAIL');
BEGIN
    IF v_fail > 0 THEN
        RAISE EXCEPTION 'Activity 2: % test(s) FAILED (see the table above). All changes rolled back.', v_fail;
    END IF;
    RAISE NOTICE 'Activity 2: no FAIL. All changes rolled back.';
END $$;
ROLLBACK;
