-- =====================================================================
-- db/tests/system/10_attendance_tests.sql           (akoma_verify only)
-- Improvement beyond the brief - attendance tracking (20_attendance.sql)
--
--   AT-01..AT-13  check-in rules: window, active booking, one per booking,
--                 time stamped by the database, accountability, privileges,
--                 never edited or deleted
--   AT-14..AT-17  voiding a mistaken check-in (owner/manager, with reason)
--   AT-18..AT-24  register and consistency with bookings / sessions
--   AT-25         legacy import of historical attendance
--   AO-*          the derived outcome (view)            -> exact values
--   AR-*          the two reports (functions)          -> exact values
--   AX-*          nothing else changed: capacity still counts checked-in
--                 members; the seed is "not recorded", not no-shows
-- Every refusal has a control. Probes run in savepoints and are undone,
-- unless marked KEEP (they build the state the outcome/report tests read).
-- Fixture rows are named P9A ...; the runner drops akoma_verify afterwards.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir _harness.sql
\set ON_ERROR_STOP 0

-- --------------------------------------------------------------------- fixtures
DO $$
DECLARE v bigint; v_type bigint;
BEGIN
    PERFORM akoma.set_actor_staff((SELECT staff_id FROM akoma.staff WHERE role = 'system'));
    PERFORM pg_temp.set_id('sys', (SELECT staff_id FROM akoma.staff WHERE role = 'system'));
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9A Manager', 'manager') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('mgr', v);
    PERFORM akoma.set_actor_staff(v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9A Desk', 'front_desk') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('desk', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9A Former Desk', 'front_desk') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('gone', v);
    UPDATE akoma.staff SET is_active = false WHERE staff_id = v;
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9A Trainer', 'general') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('tr', v);
    INSERT INTO akoma.trainer (trainer_id) VALUES (v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9A Trainer 2', 'general') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('tr2', v);
    INSERT INTO akoma.trainer (trainer_id) VALUES (v);
    INSERT INTO akoma.class_type (name) VALUES ('P9A Attendance Class') RETURNING class_type_id INTO v_type; PERFORM pg_temp.set_id('type', v_type);
    FOR i IN 1..8 LOOP
        INSERT INTO akoma.member (full_name, email) VALUES ('P9A Member ' || i, 'p9a.m' || i || '@verify.test') RETURNING member_id INTO v;
        PERFORM pg_temp.set_id('m' || i, v);
        INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)   -- PLN-09 (AK012)
        VALUES (v, (SELECT plan_id FROM akoma.membership_plan WHERE plan_code = 'PAY_AS_YOU_GO'), current_date, pg_temp.id('mgr'));
    END LOOP;

    -- s_now: starts in 3 seconds (the script then waits), FULL: capacity 4, 4 bookings
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, pg_temp.id('tr'), clock_timestamp() + interval '3 seconds', clock_timestamp() + interval '1 hour', 4, 'in_person', pg_temp.id('mgr'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('s_now', v);
    -- s_soon: starts in 29 minutes (check-in window already open); s_later: in 2 hours (not open)
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id)
    VALUES (v_type, pg_temp.id('tr2'), now() + interval '29 minutes', now() + interval '89 minutes', 6, 'virtual', 'https://meet.example/p9a', pg_temp.id('mgr'))
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('s_soon', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, pg_temp.id('tr'), now() + interval '2 hours', now() + interval '3 hours', 6, 'in_person', pg_temp.id('mgr'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('s_later', v);
    -- s_cx: a future session the studio cancels
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, pg_temp.id('tr'), now() + interval '5 hours', now() + interval '6 hours', 6, 'in_person', pg_temp.id('mgr'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('s_cx', v);

    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m1'), pg_temp.id('s_now'), pg_temp.id('desk')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b1', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m2'), pg_temp.id('s_now'), pg_temp.id('desk')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b2', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m3'), pg_temp.id('s_now'), pg_temp.id('desk')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b3', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id) VALUES (pg_temp.id('m4'), pg_temp.id('s_now'), pg_temp.id('m4')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b4', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m5'), pg_temp.id('s_soon'), pg_temp.id('desk')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b5', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m6'), pg_temp.id('s_soon'), pg_temp.id('desk')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b9', v);
    UPDATE akoma.booking SET status = 'cancelled', cancelled_by_staff_id = pg_temp.id('desk') WHERE booking_id = v;   -- b9: cancelled
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m7'), pg_temp.id('s_soon'), pg_temp.id('desk')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b10', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m6'), pg_temp.id('s_later'), pg_temp.id('desk')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b6', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m2'), pg_temp.id('s_cx'), pg_temp.id('desk')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b8', v);
    UPDATE akoma.class_session SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = pg_temp.id('mgr') WHERE session_id = pg_temp.id('s_cx');

    -- s_past: a class that ended 2 hours ago, recorded by the legacy import (administrator)
    PERFORM akoma.set_actor_staff(pg_temp.id('sys'));
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (v_type, pg_temp.id('tr2'), now() - interval '3 hours', now() - interval '2 hours', 6, 'in_person', pg_temp.id('sys'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('s_past', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_at, booked_by_staff_id) VALUES (pg_temp.id('m1'), pg_temp.id('s_past'), now() - interval '1 day', pg_temp.id('sys')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b7', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_at, booked_by_staff_id) VALUES (pg_temp.id('m8'), pg_temp.id('s_past'), now() - interval '1 day', pg_temp.id('sys')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b11', v);
END $$;
SELECT pg_sleep(4) AS "waiting for s_now to start";

-- --------------------------------------------------------------------- check-in rules
DO $$
DECLARE ins text := 'INSERT INTO akoma.attendance (booking_id, checked_in_by_staff_id) VALUES (%s, %s)';
        app text := 'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); ';
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_ok ('AT-01', 'IMP-AT1', 'CONTROL + KEEP: desk checks in m1 for the class that has just started',
        format(ins, pg_temp.id('b1'), pg_temp.id('desk')), true);
    PERFORM pg_temp.t_err('AT-02', 'IMP-AT1', 'A second check-in for the same booking',
        format(ins, pg_temp.id('b1'), pg_temp.id('desk')), '23505', 'pk_attendance');
    PERFORM pg_temp.t_ok ('AT-04', 'IMP-AT3', 'CONTROL + KEEP: check-in 29 minutes before the start (window opens at 30)',
        format(ins, pg_temp.id('b5'), pg_temp.id('desk')), true);
    PERFORM pg_temp.t_err('AT-05', 'IMP-AT3', 'Check-in 2 hours before the start',
        format(ins, pg_temp.id('b6'), pg_temp.id('desk')), 'AK011');
    PERFORM pg_temp.t_err('AT-06', 'IMP-AT3', 'Check-in after the class ended',
        format(ins, pg_temp.id('b7'), pg_temp.id('desk')), 'AK011');
    PERFORM pg_temp.t_err('AT-07', 'IMP-AT2', 'Check-in of a CANCELLED booking (window open)',
        format(ins, pg_temp.id('b9'), pg_temp.id('desk')), 'AK011');
    PERFORM pg_temp.t_err('AT-07b', 'IMP-AT2', 'Check-in for a class the studio CANCELLED',
        format(ins, pg_temp.id('b8'), pg_temp.id('desk')), 'AK011');
    PERFORM pg_temp.t_err('AT-08', 'IMP-AT1', 'Check-in recorded as already voided',
        format('INSERT INTO akoma.attendance (booking_id, checked_in_by_staff_id, voided_at, voided_by_staff_id, void_reason) VALUES (%s, %s, now(), %s, ''x'')',
               pg_temp.id('b2'), pg_temp.id('desk'), pg_temp.id('mgr')), 'AK011');
    PERFORM pg_temp.t_ok ('AT-09', 'IMP-AT7', 'CONTROL: the application login (Java) can record a check-in',
        app || format(ins, pg_temp.id('b2'), pg_temp.id('desk')));
    PERFORM pg_temp.t_err('AT-10', 'IMP-AT6, DEF-02', 'App: check-in attributed to the system "Legacy import" identity',
        app || format(ins, pg_temp.id('b2'), pg_temp.id('sys')), 'AK008');
    PERFORM pg_temp.t_err('AT-11', 'IMP-AT6, DEF-02', 'Check-in attributed to a FORMER staff member',
        format(ins, pg_temp.id('b2'), pg_temp.id('gone')), 'AK008');
    PERFORM pg_temp.t_err('AT-12', 'IMP-AT4', 'Editing the time of a check-in afterwards',
        format('UPDATE akoma.attendance SET checked_in_at = checked_in_at - interval ''10 minutes'' WHERE booking_id = %s', pg_temp.id('b1')), 'AK006');
    PERFORM pg_temp.t_err('AT-13', 'IMP-AT4', 'Deleting a check-in (owner connection)',
        format('DELETE FROM akoma.attendance WHERE booking_id = %s', pg_temp.id('b1')), 'AK009');
    PERFORM pg_temp.t_err('AT-13b', 'IMP-AT7', 'Deleting a check-in through the application login',
        app || format('DELETE FROM akoma.attendance WHERE booking_id = %s', pg_temp.id('b1')), '42501');
    PERFORM pg_temp.t_err('AT-13c', 'IMP-AT7', 'Editing check-in time through the application login (no column right)',
        app || format('UPDATE akoma.attendance SET checked_in_at = now() WHERE booking_id = %s', pg_temp.id('b1')), '42501');
END $$;

-- AT-03: the check-in time is the database's, not the client's
DO $$
DECLARE v_at timestamptz; v_out text;
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    BEGIN
        INSERT INTO akoma.attendance (booking_id, checked_in_at, checked_in_by_staff_id)
        VALUES (pg_temp.id('b2'), now() - interval '2 hours', pg_temp.id('desk')) RETURNING checked_in_at INTO v_at;
        v_out := CASE WHEN v_at = now() THEN 'stamped (= transaction time)' ELSE 'stored as supplied: ' || v_at END;
        RAISE EXCEPTION USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
              WHEN OTHERS THEN v_out := 'refused [' || SQLSTATE || '] ' || SQLERRM;
    END;
    PERFORM pg_temp.rec('AT-03', 'IMP-AT4', 'Client sends a back-dated checked_in_at', 'stamped (= transaction time)', v_out,
                        CASE WHEN v_out = 'stamped (= transaction time)' THEN 'PASS' ELSE 'FAIL' END);
END $$;

-- --------------------------------------------------------------------- voiding a mistaken check-in
DO $$
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_ok ('AT-14a', 'IMP-AT5', 'KEEP: desk checks in m3 (by mistake - m3 is not here)',
        format('INSERT INTO akoma.attendance (booking_id, checked_in_by_staff_id) VALUES (%s, %s)', pg_temp.id('b3'), pg_temp.id('desk')), true);
    PERFORM pg_temp.t_err('AT-14', 'IMP-AT5', 'Front desk tries to void it (only owner/manager may)',
        format('UPDATE akoma.attendance SET voided_by_staff_id = %s, void_reason = ''wrong member'' WHERE booking_id = %s', pg_temp.id('desk'), pg_temp.id('b3')), 'AK011');
    PERFORM pg_temp.t_err('AT-16', 'IMP-AT5', 'Manager voids WITHOUT a reason',
        format('UPDATE akoma.attendance SET voided_by_staff_id = %s WHERE booking_id = %s', pg_temp.id('mgr'), pg_temp.id('b3')), '23514', 'ck_attendance_void_consistent');
    PERFORM pg_temp.t_err('AT-16b', 'IMP-AT5', 'Manager voids with a blank reason',
        format('UPDATE akoma.attendance SET voided_by_staff_id = %s, void_reason = ''  '' WHERE booking_id = %s', pg_temp.id('mgr'), pg_temp.id('b3')), '23514', 'ck_attendance_void_reason_not_blank');
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    PERFORM pg_temp.t_ok ('AT-15', 'IMP-AT5', 'CONTROL + KEEP: manager voids it through the application login, with a reason',
        'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('mgr') || '); '
        || format('UPDATE akoma.attendance SET voided_by_staff_id = %s, void_reason = ''checked in the wrong member'' WHERE booking_id = %s; RESET ROLE', pg_temp.id('mgr'), pg_temp.id('b3')), true);
    PERFORM pg_temp.t_err('AT-17', 'IMP-AT5', 'Voiding the same check-in a second time',
        format('UPDATE akoma.attendance SET void_reason = ''again'' WHERE booking_id = %s', pg_temp.id('b3')), 'AK006');
    PERFORM pg_temp.t_eq('AT-15b', 'IMP-AT5, IMP-AT4', 'The void kept the check-in row, stamped voided_at, and the audit log has insert + update for it',
        (SELECT (a.voided_at IS NOT NULL)::text || ' / ' || a.void_reason || ' / '
                || (SELECT string_agg(l.action, ',' ORDER BY l.audit_id) FROM akoma.audit_log l WHERE l.entity_name = 'attendance' AND l.record_id = a.booking_id)
         FROM akoma.attendance a WHERE a.booking_id = pg_temp.id('b3')),
        'true / checked in the wrong member / insert,update');
END $$;

-- --------------------------------------------------------------------- register and consistency
DO $$
DECLARE reg text := 'INSERT INTO akoma.session_register (session_id, closed_by_staff_id) VALUES (%s, %s)';
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_err('AT-18', 'IMP-AT2', 'Cancelling a booking whose member is already checked in (window opened early)',
        format('UPDATE akoma.booking SET status = ''cancelled'', cancelled_by_staff_id = %s WHERE booking_id = %s', pg_temp.id('desk'), pg_temp.id('b5')), 'AK011');
    PERFORM pg_temp.t_ok ('AT-18b', 'IMP-AT2 control', 'CONTROL: cancelling another booking of the same class (not checked in) still works',
        format('UPDATE akoma.booking SET status = ''cancelled'', cancelled_by_staff_id = %s WHERE booking_id = %s', pg_temp.id('desk'), pg_temp.id('b10')));
    PERFORM pg_temp.t_err('AT-19', 'IMP-AT8', 'Closing the register of a class that has not started',
        format(reg, pg_temp.id('s_soon'), pg_temp.id('tr2')), 'AK011');
    PERFORM pg_temp.t_err('AT-24', 'IMP-AT8', 'Closing the register of a CANCELLED class',
        format(reg, pg_temp.id('s_cx'), pg_temp.id('tr')), 'AK011');
    PERFORM akoma.set_actor_staff(pg_temp.id('tr'));
    PERFORM pg_temp.t_ok ('AT-20', 'IMP-AT8', 'CONTROL + KEEP: the trainer closes the register of the class that started (app login)',
        'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('tr') || '); ' || format(reg, pg_temp.id('s_now'), pg_temp.id('tr')) || '; RESET ROLE', true);
    PERFORM pg_temp.t_err('AT-20b', 'IMP-AT8', 'Closing the same register twice',
        format(reg, pg_temp.id('s_now'), pg_temp.id('tr')), '23505', 'pk_session_register');
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_err('AT-21', 'IMP-AT8', 'Check-in after the register was closed (m4 arrives late)',
        format('INSERT INTO akoma.attendance (booking_id, checked_in_by_staff_id) VALUES (%s, %s)', pg_temp.id('b4'), pg_temp.id('desk')), 'AK011');
    PERFORM pg_temp.t_err('AT-22', 'IMP-AT8', 'Re-opening a register (editing closed_at)',
        format('UPDATE akoma.session_register SET closed_at = now() - interval ''1 hour'' WHERE session_id = %s', pg_temp.id('s_now')), 'AK006');
    PERFORM pg_temp.t_err('AT-22b', 'IMP-AT8', 'Deleting a register',
        format('DELETE FROM akoma.session_register WHERE session_id = %s', pg_temp.id('s_now')), 'AK009');
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    PERFORM pg_temp.t_err('AT-23', 'IMP-AT2', 'Cancelling a class whose register is closed / has check-ins',
        format('UPDATE akoma.class_session SET status = ''cancelled'', cancelled_at = now(), cancelled_by_staff_id = %s WHERE session_id = %s', pg_temp.id('mgr'), pg_temp.id('s_now')), 'AK011');
    PERFORM pg_temp.t_ok ('AT-23b', 'IMP-AT2 control', 'CONTROL: cancelling a class with no check-ins (s_later) still works',
        format('UPDATE akoma.class_session SET status = ''cancelled'', cancelled_at = now(), cancelled_by_staff_id = %s WHERE session_id = %s', pg_temp.id('mgr'), pg_temp.id('s_later')));
END $$;

-- AT-25: the legacy import may load historical attendance with its own times
DO $$
DECLARE v_at timestamptz; v_out text;
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('sys'));
    BEGIN
        INSERT INTO akoma.attendance (booking_id, checked_in_at, checked_in_by_staff_id)
        VALUES (pg_temp.id('b7'), (SELECT starts_at + interval '5 minutes' FROM akoma.class_session WHERE session_id = pg_temp.id('s_past')), pg_temp.id('sys'))
        RETURNING checked_in_at INTO v_at;
        INSERT INTO akoma.session_register (session_id, closed_at, closed_by_staff_id)
        VALUES (pg_temp.id('s_past'), (SELECT ends_at FROM akoma.class_session WHERE session_id = pg_temp.id('s_past')), pg_temp.id('sys'));
        v_out := CASE WHEN v_at = (SELECT starts_at + interval '5 minutes' FROM akoma.class_session WHERE session_id = pg_temp.id('s_past'))
                      THEN 'kept as supplied' ELSE 'changed to ' || v_at END;
        RAISE EXCEPTION USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
              WHEN OTHERS THEN v_out := 'refused [' || SQLSTATE || '] ' || SQLERRM;
    END;
    PERFORM pg_temp.rec('AT-25', 'IMP-AT4, AMB-29', 'Legacy import (administrator) loads historical attendance + closes the old register',
                        'kept as supplied', v_out, CASE WHEN v_out = 'kept as supplied' THEN 'PASS' ELSE 'FAIL' END);
END $$;

-- --------------------------------------------------------------------- outcomes (view) - exact values
DO $$
BEGIN
    PERFORM pg_temp.t_eq('AO-01', 'IMP-AT9', 'Started class with closed register (capacity 4): m1 checked in, m2 never came, m3 check-in voided, m4 late after closing',
        (SELECT string_agg(outcome, ', ' ORDER BY booking_id) FROM akoma.v_booking_attendance WHERE session_id = pg_temp.id('s_now')),
        'attended, no-show, no-show, no-show');
    PERFORM pg_temp.t_eq('AO-02', 'IMP-AT9', 'Class starting in 29 min: m5 checked in early, m6 cancelled, m7 not yet (no register)',
        (SELECT string_agg(outcome, ', ' ORDER BY booking_id) FROM akoma.v_booking_attendance WHERE session_id = pg_temp.id('s_soon')),
        'attended, cancelled booking, upcoming');
    PERFORM pg_temp.t_eq('AO-03', 'IMP-AT9', 'Class the studio cancelled / past class with no register (= migrated history)',
        (SELECT string_agg(outcome, ', ' ORDER BY session_id, booking_id) FROM akoma.v_booking_attendance WHERE session_id IN (pg_temp.id('s_cx'), pg_temp.id('s_past'))),
        'class cancelled, not recorded, not recorded');
    PERFORM pg_temp.t_eq('AO-04', 'IMP-AT9', 'The voided check-in is not shown as a check-in time',
        (SELECT coalesce(checked_in_at::text, 'none') FROM akoma.v_booking_attendance WHERE booking_id = pg_temp.id('b3')), 'none');
END $$;

-- --------------------------------------------------------------------- reports (functions) - exact values
DO $$
DECLARE f timestamptz := now() - interval '1 day'; t timestamptz := now() + interval '1 day';
BEGIN
    PERFORM pg_temp.t_eq('AR-01', 'IMP-AT10', 'attendance_by_class: the started class - booked / attended / no-shows / register / places lost (class was full)',
        (SELECT booked || ' / ' || attended || ' / ' || no_shows || ' / ' || register || ' / ' || places_lost_in_full_class
         FROM akoma.attendance_by_class(f, t) WHERE session_id = pg_temp.id('s_now')),
        '4 / 1 / 3 / closed / 3');
    PERFORM pg_temp.t_eq('AR-02', 'IMP-AT10', 'attendance_by_class: the 29-minute class (not full, no register) and the past class (not recorded)',
        (SELECT string_agg(booked || '/' || attended || '/' || no_shows || '/' || register || '/' || places_lost_in_full_class, ' ; ' ORDER BY starts_at)
         FROM akoma.attendance_by_class(f, t) WHERE session_id IN (pg_temp.id('s_soon'), pg_temp.id('s_past'))),
        '2/0/0/not recorded/0 ; 2/1/0/not recorded/0');
    PERFORM pg_temp.t_eq('AR-03', 'IMP-AT10', 'attendance_by_class leaves out cancelled classes',
        (SELECT count(*)::text FROM akoma.attendance_by_class(f, t) WHERE session_id = pg_temp.id('s_cx')), '0');
    PERFORM pg_temp.t_eq('AR-04', 'IMP-AT10', 'attendance_by_member: m1 attended 1 of 1 recorded (+1 not recorded)',
        (SELECT recorded_classes || ' / ' || attended || ' / ' || no_shows || ' / ' || not_recorded || ' / ' || follow_up
         FROM akoma.attendance_by_member(f, t) WHERE member_id = pg_temp.id('m1')),
        '1 / 1 / 0 / 1 / attending');
    PERFORM pg_temp.t_eq('AR-05', 'IMP-AT10', 'attendance_by_member: m2 and m3 (one recorded class, never came) flagged',
        (SELECT string_agg(recorded_classes || '/' || attended || '/' || no_shows || '/' || no_show_rate_pct || '/' || follow_up, ' ; ' ORDER BY member_id)
         FROM akoma.attendance_by_member(f, t) WHERE member_id IN (pg_temp.id('m2'), pg_temp.id('m3'))),
        '1/0/1/100.0/booked but never came ; 1/0/1/100.0/booked but never came');
    PERFORM pg_temp.t_eq('AR-06', 'IMP-AT10, BQ-style', 'attendance_by_member keeps members with NOTHING in the period (LEFT JOIN): m8 (past, not recorded) and a seed member',
        (SELECT string_agg(full_name || '=' || follow_up, ' ; ' ORDER BY full_name) FROM akoma.attendance_by_member(f, t)
         WHERE member_id IN (pg_temp.id('m8'), (SELECT member_id FROM akoma.member WHERE email = 'kwame.o@example.com'))),
        'Kwame Owusu=nothing recorded ; P9A Member 8=nothing recorded');
    PERFORM pg_temp.t_eq('AR-07', 'IMP-AT10', 'attendance_by_member lists every active member exactly once',
        (SELECT (count(*) = (SELECT count(*) FROM akoma.member WHERE status = 'active') AND count(*) = count(DISTINCT member_id))::text
         FROM akoma.attendance_by_member(f, t)), 'true');
END $$;

-- --------------------------------------------------------------------- nothing else changed
DO $$
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_eq('AX-01', 'CAP-01', 'A checked-in member still holds the place: the started class is still 4 of 4 active bookings',
        (SELECT count(*)::text FROM akoma.booking WHERE session_id = pg_temp.id('s_now') AND status = 'booked'), '4');
    PERFORM pg_temp.t_eq('AX-02', 'BR-02, IMP-AT9', 'All 93 bookings migrated from the spreadsheet are "not recorded" - nobody is labelled a no-show without a register',
        (SELECT string_agg(outcome || '=' || n, ', ') FROM (SELECT outcome, count(*) n FROM akoma.v_booking_attendance v
           JOIN akoma.booking b USING (booking_id) WHERE b.legacy_booking_id IS NOT NULL GROUP BY outcome) x), 'not recorded=93');
    PERFORM pg_temp.t_err('AX-03', 'CAP-01', 'Booking rules unchanged: a 5th booking for the started class is still refused (AK002)',
        format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)', pg_temp.id('m5'), pg_temp.id('s_now'), pg_temp.id('desk')), 'AK002');
END $$;

\ir _report.sql
