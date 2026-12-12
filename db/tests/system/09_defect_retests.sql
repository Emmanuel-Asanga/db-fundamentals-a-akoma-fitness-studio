-- =====================================================================
-- db/tests/system/09_defect_retests.sql            (akoma_verify only)
-- Phase 9 - Activity 9 - retests of the corrected defects, with their
-- full scope and a CONTROL for every refusal (so a refusal is proven to
-- come from the rule under test, not from something else).
--
--   R01-*  DEF-01  scheduled sessions need an active trainer; a trainer
--                  with future scheduled sessions cannot be deactivated
--   R02-*  DEF-02  the application cannot name the system "Legacy import"
--                  identity, or a former staff member, as the actor -
--                  on EVERY column the audit trusts
--   R16-*  OBS-16  the database stamps cancelled_at
-- DEF-03 (Q3) is retested by the Activity 5 suite (BQ-03j/k/l), DEF-04 by
-- the Activity 6 suite (J-S03), because those suites own the evidence.
--
-- Every probe runs in a savepoint and is undone. The fixture rows (all
-- named P9R ...) stay in the throw-away akoma_verify, which the runner drops.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir ../system/_harness.sql
\set ON_ERROR_STOP 0

DO $$
DECLARE v bigint;
BEGIN
    PERFORM akoma.set_actor_staff((SELECT staff_id FROM akoma.staff WHERE role = 'system'));   -- administrator creates the fixtures
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9R Manager', 'manager') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('mgr', v);
    PERFORM akoma.set_actor_staff(v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9R Desk', 'front_desk') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('desk', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9R Former Desk', 'front_desk') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('gone', v);
    UPDATE akoma.staff SET is_active = false WHERE staff_id = v;
    PERFORM pg_temp.set_id('sys', (SELECT staff_id FROM akoma.staff WHERE role = 'system'));

    -- trainers: active (ta, tb), trainer flag off (toff), staff row off (sgone)
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9R Trainer A', 'general') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('ta', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9R Trainer B', 'general') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('tb', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9R Trainer Off', 'general') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('toff', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9R Trainer Left', 'general') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('sgone', v);
    INSERT INTO akoma.trainer (trainer_id) VALUES (pg_temp.id('ta')), (pg_temp.id('tb')), (pg_temp.id('toff')), (pg_temp.id('sgone'));
    UPDATE akoma.trainer SET is_active = false WHERE trainer_id = pg_temp.id('toff');
    UPDATE akoma.staff   SET is_active = false WHERE staff_id   = pg_temp.id('sgone');   -- trainer flag still true

    INSERT INTO akoma.class_type (name) VALUES ('P9R Type') RETURNING class_type_id INTO v; PERFORM pg_temp.set_id('type', v);
    INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('P9R_PLAN', 'P9R plan', 'per month') RETURNING plan_id INTO v; PERFORM pg_temp.set_id('plan', v);
    INSERT INTO akoma.member (full_name, email) VALUES ('P9R Member 1', 'p9r.m1@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('m1', v);
    INSERT INTO akoma.member (full_name, email) VALUES ('P9R Member 2', 'p9r.m2@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('m2', v);
    -- 2026-12-12 (PLN-09 now a database rule, AK012): members who book need a plan.
    -- m3 stays plan-less for the period probes R02-f / R02-f2.
    INSERT INTO akoma.member (full_name, email) VALUES ('P9R Member 3', 'p9r.m3@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('m3', v);
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
    VALUES (pg_temp.id('m1'), pg_temp.id('plan'), current_date, pg_temp.id('mgr')),
           (pg_temp.id('m2'), pg_temp.id('plan'), current_date, pg_temp.id('mgr'));

    -- s_ta: future session led by trainer A (blocks A's deactivation); s_tb: future session by B
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('ta'), now() + interval '20 days', now() + interval '20 days 1 hour', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('s_ta', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() + interval '21 days', now() + interval '21 days 1 hour', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('s_tb', v);
    -- a booking to cancel (m1 on s_tb)
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m1'), pg_temp.id('s_tb'), pg_temp.id('desk'))
    RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b1', v);
    -- a session that has already started (legacy import may create it) with a legacy booking
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('tb'), now() - interval '30 minutes', now() + interval '30 minutes', 5, 'in_person', pg_temp.id('sys'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('s_now', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_at, booked_by_staff_id) VALUES (pg_temp.id('m2'), pg_temp.id('s_now'), now() - interval '2 days', pg_temp.id('sys'))
    RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b_now', v);
END $$;

-- =====================================================================
-- R01  DEF-01 trainer availability (VR-11, BR-06)
-- =====================================================================
DO $$
DECLARE ins text := 'INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id) '
                 || 'VALUES (%s, %s, now() + interval ''30 days'', now() + interval ''30 days 1 hour'', 5, ''in_person'', %s, pg_temp.room())';
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    PERFORM pg_temp.t_ok ('R01-a', 'VR-11 control', 'CONTROL: ACTIVE trainer leads a new session',
        format(ins, pg_temp.id('type'), pg_temp.id('ta'), pg_temp.id('mgr')));
    PERFORM pg_temp.t_err('R01-b', 'VR-11, DEF-01', 'New session for a trainer whose TRAINER flag is off (= DB-11b)',
        format(ins, pg_temp.id('type'), pg_temp.id('toff'), pg_temp.id('mgr')), 'AK010');
    PERFORM pg_temp.t_err('R01-c', 'VR-11, DEF-01', 'New session for a trainer whose STAFF row is inactive (left the studio)',
        format(ins, pg_temp.id('type'), pg_temp.id('sgone'), pg_temp.id('mgr')), 'AK010');
    PERFORM pg_temp.t_err('R01-d', 'VR-11, DEF-01', 'Same as R01-b through the application role (= J-A03 path)',
        'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); '
        || format(ins, pg_temp.id('type'), pg_temp.id('toff'), pg_temp.id('desk')), 'AK010');
    PERFORM pg_temp.t_err('R01-e', 'VR-11, DEF-01', 'Reassign an existing session to an inactive trainer',
        format('UPDATE akoma.class_session SET trainer_id = %s WHERE session_id = %s', pg_temp.id('toff'), pg_temp.id('s_tb')), 'AK010');
    PERFORM pg_temp.t_ok ('R01-f', 'VR-11 control', 'CONTROL: reassign the same session to another ACTIVE trainer',
        format('UPDATE akoma.class_session SET trainer_id = %s WHERE session_id = %s', pg_temp.id('ta'), pg_temp.id('s_tb')));
    PERFORM pg_temp.t_ok ('R01-g', 'VR-11 control', 'CONTROL: an unrelated change (capacity) to a session is not affected',
        format('UPDATE akoma.class_session SET capacity = 6 WHERE session_id = %s', pg_temp.id('s_tb')));
    PERFORM pg_temp.t_ok ('R01-h', 'VR-11, AMB-29', 'Legacy import (administrator as system identity) may still record a session of a trainer who has since left',
        format(ins, pg_temp.id('type'), pg_temp.id('toff'), pg_temp.id('sys')));
    PERFORM pg_temp.t_err('R01-i', 'VR-11, DEF-01', 'Unknown trainer still reported by the foreign key, not by the new rule',
        format(ins, pg_temp.id('type'), -1, pg_temp.id('mgr')), '23503', 'fk_class_session_trainer');

    -- owner decision: no deactivation while future scheduled sessions exist
    PERFORM pg_temp.t_err('R01-j', 'VR-11, DEF-01 decision', 'Deactivate trainer A (trainer flag) while A leads a future scheduled session',
        format('UPDATE akoma.trainer SET is_active = false WHERE trainer_id = %s', pg_temp.id('ta')), 'AK010');
    PERFORM pg_temp.t_err('R01-k', 'VR-11, DEF-01 decision', 'Deactivate trainer A''s STAFF row while A leads a future scheduled session',
        format('UPDATE akoma.staff SET is_active = false WHERE staff_id = %s', pg_temp.id('ta')), 'AK010');
    PERFORM pg_temp.t_ok ('R01-l', 'VR-11 control', 'CONTROL: after A''s future session is cancelled, A can be deactivated',
        format('UPDATE akoma.class_session SET status = ''cancelled'', cancelled_at = now(), cancelled_by_staff_id = %s WHERE session_id = %s; '
               || 'UPDATE akoma.trainer SET is_active = false WHERE trainer_id = %s', pg_temp.id('mgr'), pg_temp.id('s_ta'), pg_temp.id('ta')));
    PERFORM pg_temp.t_ok ('R01-m', 'VR-11 control', 'CONTROL: a seed trainer whose sessions are all in the PAST can be deactivated',
        'UPDATE akoma.trainer SET is_active = false WHERE trainer_id = (SELECT t.trainer_id FROM akoma.trainer t JOIN akoma.staff s ON s.staff_id = t.trainer_id '
        || 'WHERE s.full_name NOT LIKE ''P9%'' AND NOT EXISTS (SELECT 1 FROM akoma.class_session c WHERE c.trainer_id = t.trainer_id AND c.starts_at > now()) ORDER BY 1 LIMIT 1)');
    PERFORM pg_temp.t_ok ('R01-n', 'VR-11 control', 'CONTROL: a staff member who is not a trainer can still be deactivated',
        format('UPDATE akoma.staff SET is_active = false WHERE staff_id = %s', pg_temp.id('desk')));
END $$;

-- =====================================================================
-- R02  DEF-02 accountable actor (VR-30, NFR-11) - app role, actor = desk
-- =====================================================================
DO $$
DECLARE app text := 'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); ';
BEGIN
    PERFORM pg_temp.t_err('R02-a', 'VR-30, DEF-02', 'App: NEW booking attributed to the system identity (= HIS-10m)',
        app || format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)', pg_temp.id('m2'), pg_temp.id('s_tb'), pg_temp.id('sys')), 'AK008');
    PERFORM pg_temp.t_ok ('R02-a2', 'VR-30 control', 'CONTROL for R02-a: the same booking attributed to the real front-desk user',
        app || format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)', pg_temp.id('m2'), pg_temp.id('s_tb'), pg_temp.id('desk')));
    PERFORM pg_temp.t_err('R02-b', 'VR-30, DEF-02', 'App: booking CANCELLATION attributed to the system identity',
        app || format('UPDATE akoma.booking SET status = ''cancelled'', cancelled_at = now(), cancelled_by_staff_id = %s WHERE booking_id = %s', pg_temp.id('sys'), pg_temp.id('b1')), 'AK008');
    PERFORM pg_temp.t_err('R02-c', 'VR-30, DEF-02', 'App: new SESSION created_by the system identity',
        app || format('INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id) '
                      || 'VALUES (%s, %s, now() + interval ''31 days'', now() + interval ''31 days 1 hour'', 5, ''in_person'', %s, pg_temp.room())', pg_temp.id('type'), pg_temp.id('tb'), pg_temp.id('sys')), 'AK008');
    PERFORM pg_temp.t_err('R02-d', 'VR-30, DEF-02', 'App: SESSION cancellation attributed to the system identity (= J-A01 path)',
        app || format('UPDATE akoma.class_session SET status = ''cancelled'', cancelled_at = now(), cancelled_by_staff_id = %s WHERE session_id = %s', pg_temp.id('sys'), pg_temp.id('s_tb')), 'AK008');
    PERFORM pg_temp.t_err('R02-e', 'VR-30, DEF-02', 'App: PRICE recorded_by the system identity',
        app || format('INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (%s, 99.00, current_date + 40, %s)', pg_temp.id('plan'), pg_temp.id('sys')), 'AK008');
    PERFORM pg_temp.t_err('R02-f', 'VR-30, DEF-02', 'App: MEMBERSHIP PERIOD recorded_by the system identity',
        app || format('INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (%s, %s, current_date, %s)', pg_temp.id('m3'), pg_temp.id('plan'), pg_temp.id('sys')), 'AK008');
    PERFORM pg_temp.t_ok ('R02-f2', 'VR-30 control', 'CONTROL for R02-f: the same period recorded by the real front-desk user',
        app || format('INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (%s, %s, current_date, %s)', pg_temp.id('m3'), pg_temp.id('plan'), pg_temp.id('desk')));
    PERFORM pg_temp.t_err('R02-g', 'VR-30, VR-32, DEF-02', 'Notes role: NOTE written_by the system identity',
        'SET LOCAL ROLE akoma_notes_role; SELECT akoma.set_actor_staff(' || pg_temp.id('mgr') || '); '
        || format('INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (%s, ''goal'', ''P9R'', %s)', pg_temp.id('m1'), pg_temp.id('sys')), 'AK008');
    PERFORM pg_temp.t_err('R02-h', 'VR-30, DEF-02', 'App: booking attributed to a FORMER (inactive) staff member (= HIS-10p)',
        app || format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)', pg_temp.id('m2'), pg_temp.id('s_tb'), pg_temp.id('gone')), 'AK008');
    PERFORM pg_temp.t_err('R02-i', 'VR-30, DEF-02', 'App: cancellation attributed to a FORMER staff member',
        app || format('UPDATE akoma.booking SET status = ''cancelled'', cancelled_at = now(), cancelled_by_staff_id = %s WHERE booking_id = %s', pg_temp.id('gone'), pg_temp.id('b1')), 'AK008');
    PERFORM pg_temp.t_ok ('R02-j', 'VR-30, AMB-29 control', 'CONTROL: the administrator (legacy import) may still record a booking as the system identity',
        format('SELECT akoma.set_actor_staff(%s); INSERT INTO akoma.booking (member_id, session_id, booked_at, booked_by_staff_id) VALUES (%s, %s, now() - interval ''1 day'', %s)',
               pg_temp.id('sys'), pg_temp.id('m2'), pg_temp.id('s_tb'), pg_temp.id('sys')));
    PERFORM pg_temp.t_ok ('R02-k', 'VR-28 decision', 'Decided behaviour (OBS-15): two ACTIVE real staff - actor desk, row names the manager - is accepted',
        app || format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)', pg_temp.id('m2'), pg_temp.id('s_tb'), pg_temp.id('mgr')));
END $$;

-- R02-l: the refusal leaves no trace (no booking, no audit row)
DO $$
DECLARE n_b bigint; n_a bigint;
BEGIN
    SELECT count(*) INTO n_b FROM akoma.booking WHERE member_id = pg_temp.id('m2') AND session_id = pg_temp.id('s_tb');
    SELECT count(*) INTO n_a FROM akoma.audit_log WHERE entity_name = 'booking' AND changed_by_staff_id = pg_temp.id('sys')
                                                   AND (new_values ->> 'member_id')::bigint = pg_temp.id('m2') AND (new_values ->> 'session_id')::bigint = pg_temp.id('s_tb');
    PERFORM pg_temp.t_eq('R02-l', 'VR-30', 'After R02-a..k (all undone): bookings of m2 on that session / audit rows for them naming the system identity',
        n_b || ' / ' || n_a, '0 / 0');
END $$;

-- =====================================================================
-- R16  OBS-16 the database stamps cancelled_at (VR-24, BKG-07)
-- =====================================================================
DO $$
DECLARE v_at timestamptz; v_out text;
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    -- (a) staff, back-dated by a week: stored value must be the transaction time
    BEGIN
        UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now() - interval '7 days', cancelled_by_staff_id = pg_temp.id('desk')
         WHERE booking_id = pg_temp.id('b1') RETURNING cancelled_at INTO v_at;
        v_out := CASE WHEN v_at = now() THEN 'stamped (= transaction time)' ELSE 'stored as supplied: ' || v_at END;
        RAISE EXCEPTION USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
              WHEN OTHERS THEN v_out := 'refused [' || SQLSTATE || '] ' || SQLERRM;
    END;
    PERFORM pg_temp.rec('R16-a', 'VR-24, OBS-16', 'Staff cancellation with cancelled_at a week in the past', 'stamped (= transaction time)', v_out,
                        CASE WHEN v_out = 'stamped (= transaction time)' THEN 'PASS' ELSE 'FAIL' END);
    -- (b) the member cancels their own booking online, supplying a time
    BEGIN
        PERFORM akoma.set_actor_member(pg_temp.id('m1'));
        UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now() + interval '3 days', cancelled_by_member_id = pg_temp.id('m1')
         WHERE booking_id = pg_temp.id('b1') RETURNING cancelled_at INTO v_at;
        v_out := CASE WHEN v_at = now() THEN 'stamped (= transaction time)' ELSE 'stored as supplied: ' || v_at END;
        RAISE EXCEPTION USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
              WHEN OTHERS THEN v_out := 'refused [' || SQLSTATE || '] ' || SQLERRM;
    END;
    PERFORM pg_temp.rec('R16-b', 'VR-24, OBS-16', 'Member self-cancellation online with cancelled_at in the future', 'stamped (= transaction time)', v_out,
                        CASE WHEN v_out = 'stamped (= transaction time)' THEN 'PASS' ELSE 'FAIL' END);
    -- (d) legacy import keeps the historical time it supplies
    BEGIN
        PERFORM akoma.set_actor_staff(pg_temp.id('sys'));
        UPDATE akoma.booking SET status = 'cancelled', cancelled_at = booked_at + interval '1 hour', cancelled_by_staff_id = pg_temp.id('sys')
         WHERE booking_id = pg_temp.id('b_now') RETURNING cancelled_at INTO v_at;
        v_out := CASE WHEN v_at = (SELECT booked_at + interval '1 hour' FROM akoma.booking WHERE booking_id = pg_temp.id('b_now')) THEN 'kept as supplied (historical)'
                      ELSE 'changed to ' || v_at END;
        RAISE EXCEPTION USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
              WHEN OTHERS THEN v_out := 'refused [' || SQLSTATE || '] ' || SQLERRM;
    END;
    PERFORM pg_temp.rec('R16-d', 'VR-24, AMB-29', 'Legacy import (administrator) cancels with a historical time', 'kept as supplied (historical)', v_out,
                        CASE WHEN v_out = 'kept as supplied (historical)' THEN 'PASS' ELSE 'FAIL' END);
END $$;
DO $$
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_err('R16-c', 'VR-24, OBS-16', 'App inserts a booking that is ALREADY cancelled (a second route to a chosen time)',
        'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); '
        || format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, status, cancelled_at, cancelled_by_staff_id) VALUES (%s, %s, %s, ''cancelled'', now(), %s)',
                  pg_temp.id('m2'), pg_temp.id('s_tb'), pg_temp.id('desk'), pg_temp.id('desk')), 'AK003');
    PERFORM pg_temp.t_err('R16-e', 'VR-24, AMB-22', 'Cancelling AFTER the class started is still refused (and can no longer be dodged by back-dating)',
        format('UPDATE akoma.booking SET status = ''cancelled'', cancelled_at = now() - interval ''1 hour'', cancelled_by_staff_id = %s WHERE booking_id = %s',
               pg_temp.id('desk'), pg_temp.id('b_now')), 'AK002');
    PERFORM pg_temp.t_err('R16-f', 'VR-08 control', 'An invalid status is still reported by its own constraint (not by the new rule)',
        format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, status) VALUES (%s, %s, %s, ''attended'')',
               pg_temp.id('m2'), pg_temp.id('s_tb'), pg_temp.id('desk')), '23514');   -- a status CHECK (as DB-08u), not AK003
END $$;
\ir ../system/_report.sql
