-- =====================================================================
-- db/tests/system/12_review_fixes_tests.sql       (akoma_verify only)
-- Tests for the changes made after the grading review (2026-12-12,
-- MODEL.md section 17):
--
--   RM-*   rooms: a room is never booked twice; only in-person sessions
--          have a room; a new in-person session must name one (AK014);
--          inactive rooms; history (AMB-01)
--   BR-*   booking rules: a plan is needed on the booking day (PLN-09,
--          AK012); a member never holds two overlapping classes, also
--          after a reschedule (AMB-46, AK013); legacy import exempt
--   MD-*   member delete: only a member with no history may be deleted
--          (AMB-47, AK009 otherwise); the delete is audited
--
-- Needs the seeded build (run_seed.sql). Probes through the application
-- role run in a savepoint and are undone; fixture rows are named P12 ...
-- and stay in the throw-away akoma_verify, which the runner drops.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir ../system/_harness.sql
\set ON_ERROR_STOP 0

DO $$
BEGIN
    PERFORM pg_temp.set_id('sys',       (SELECT staff_id FROM akoma.staff WHERE role = 'system'));
    PERFORM pg_temp.set_id('desk',      (SELECT staff_id FROM akoma.staff WHERE full_name = 'Esi (front desk)'));
    PERFORM pg_temp.set_id('daniel',    (SELECT staff_id FROM akoma.staff WHERE full_name = 'Daniel K.'));
    PERFORM pg_temp.set_id('comfort',   (SELECT staff_id FROM akoma.staff WHERE full_name = 'Comfort A.'));
    PERFORM pg_temp.set_id('priscilla', (SELECT staff_id FROM akoma.staff WHERE full_name = 'Priscilla O.'));
    PERFORM pg_temp.set_id('yoga',      (SELECT class_type_id FROM akoma.class_type WHERE name = 'Yoga'));
    PERFORM pg_temp.set_id('past', (SELECT cs.session_id FROM akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id)
                                    WHERE ct.name = 'Strength' AND cs.starts_at = TIMESTAMP '2025-02-07 12:00' AT TIME ZONE 'Africa/Accra'));
END $$;

-- ================================================================ rooms
-- Fixture: two active rooms and one inactive room; one future session in
-- room A (Comfort, day+40 10:00-11:00), created by the front desk.
DO $$
DECLARE v bigint; t0 timestamptz := date_trunc('day', now()) + interval '40 days 10 hours';
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    INSERT INTO akoma.room (name) VALUES ('P12 Studio A') RETURNING room_id INTO v; PERFORM pg_temp.set_id('roomA', v);
    INSERT INTO akoma.room (name) VALUES ('P12 Studio B') RETURNING room_id INTO v; PERFORM pg_temp.set_id('roomB', v);
    INSERT INTO akoma.room (name, is_active) VALUES ('P12 Old room', false) RETURNING room_id INTO v; PERFORM pg_temp.set_id('roomOld', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('yoga'), pg_temp.id('comfort'), t0, t0 + interval '1 hour', 8, 'in_person', pg_temp.id('desk'), pg_temp.id('roomA'))
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('sA', v);
    -- a second future session in a room of its own (Priscilla, same time; Daniel stays free for RM-a..d)
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('yoga'), pg_temp.id('priscilla'), t0, t0 + interval '1 hour', 8, 'in_person', pg_temp.id('desk'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('sOther', v);
END $$;

DO $$
DECLARE
    app text := 'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); ';
    ins text := 'INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id, room_id) VALUES ';
    t0  text := quote_literal(date_trunc('day', now()) + interval '40 days 10 hours') || '::timestamptz';
BEGIN
    PERFORM pg_temp.t_err('RM-a', 'AMB-01', 'Another trainer''s class in the SAME room at an overlapping time (10:30-11:30)',
        app || ins || format('(%s, %s, %s + interval ''30 minutes'', %s + interval ''90 minutes'', 8, ''in_person'', NULL, %s, %s)',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('desk'), pg_temp.id('roomA')),
        '23P01', 'ex_class_session_room_no_overlap');
    PERFORM pg_temp.t_ok('RM-b', 'AMB-01 control', 'Same time, DIFFERENT room',
        app || ins || format('(%s, %s, %s, %s + interval ''1 hour'', 8, ''in_person'', NULL, %s, %s)',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('desk'), pg_temp.id('roomB')));
    PERFORM pg_temp.t_ok('RM-c', 'AMB-01 control', 'Same room, back to back (11:00-12:00, half-open ranges)',
        app || ins || format('(%s, %s, %s + interval ''1 hour'', %s + interval ''2 hours'', 8, ''in_person'', NULL, %s, %s)',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('desk'), pg_temp.id('roomA')));
    PERFORM pg_temp.t_err('RM-d', 'AMB-01 (2026-12-12 evaluation)', 'A new IN-PERSON class with NO room',
        app || ins || format('(%s, %s, %s, %s + interval ''1 hour'', 8, ''in_person'', NULL, %s, NULL)',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('desk')),
        'AK014');
    PERFORM pg_temp.t_ok('RM-d2', 'AMB-01 control', 'A new VIRTUAL class with no room',
        app || ins || format('(%s, %s, %s + interval ''12 hours'', %s + interval ''13 hours'', 8, ''virtual'', ''https://meet.test/p12d2'', %s, NULL)',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('desk')));
    PERFORM pg_temp.t_err('RM-d3', 'AMB-01 (2026-12-12 evaluation)', 'Changing a virtual class to IN PERSON without giving it a room',
        app || ins || format('(%s, %s, %s + interval ''12 hours'', %s + interval ''13 hours'', 8, ''virtual'', ''https://meet.test/p12d3'', %s, NULL); ',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('desk'))
            || 'UPDATE akoma.class_session SET delivery_mode = ''in_person'', join_details = NULL WHERE join_details = ''https://meet.test/p12d3''',
        'AK014');
    PERFORM pg_temp.t_ok('RM-d4', 'AMB-01 control', 'Changing a virtual class to in person WITH a room',
        app || ins || format('(%s, %s, %s + interval ''12 hours'', %s + interval ''13 hours'', 8, ''virtual'', ''https://meet.test/p12d4'', %s, NULL); ',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('desk'))
            || format('UPDATE akoma.class_session SET delivery_mode = ''in_person'', join_details = NULL, room_id = %s WHERE join_details = ''https://meet.test/p12d4''', pg_temp.id('roomB')));
    PERFORM pg_temp.t_err('RM-d5', 'AMB-01 (2026-12-12 evaluation)', 'Taking the room away from a scheduled in-person class',
        app || format('UPDATE akoma.class_session SET room_id = NULL WHERE session_id = %s', pg_temp.id('sOther')),
        'AK014');
    PERFORM pg_temp.t_ok('RM-d6', 'AMB-01 control, legacy import', 'Legacy import (admin login, system identity) may still create an in-person class with no room',
        format('SELECT akoma.set_actor_staff(%1$s); ', pg_temp.id('sys'))
            || ins || format('(%s, %s, %s + interval ''14 hours'', %s + interval ''15 hours'', 8, ''in_person'', NULL, %s, NULL)',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('sys')));
    PERFORM pg_temp.t_err('RM-e', 'AMB-01, VIR-04', 'A VIRTUAL class given a room',
        app || ins || format('(%s, %s, %s + interval ''5 hours'', %s + interval ''6 hours'', 8, ''virtual'', ''https://meet.test/p12'', %s, %s)',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('desk'), pg_temp.id('roomB')),
        '23514', 'ck_class_session_room_only_in_person');
    PERFORM pg_temp.t_err('RM-f', 'AMB-01', 'Moving a session INTO a room that is taken at that time (UPDATE room_id)',
        app || format('UPDATE akoma.class_session SET room_id = %s WHERE session_id = %s', pg_temp.id('roomA'), pg_temp.id('sOther')),
        '23P01', 'ex_class_session_room_no_overlap');
    PERFORM pg_temp.t_ok('RM-g', 'AMB-01 control', 'Cancelling the class frees its room for another class at that time',
        app || format('UPDATE akoma.class_session SET status = ''cancelled'', cancelled_at = now(), cancelled_by_staff_id = %1$s WHERE session_id = %2$s; '
                      'UPDATE akoma.class_session SET room_id = %3$s WHERE session_id = %4$s',
                      pg_temp.id('desk'), pg_temp.id('sA'), pg_temp.id('roomA'), pg_temp.id('sOther')));
    PERFORM pg_temp.t_err('RM-h', 'AMB-01', 'A new class in an INACTIVE room',
        app || ins || format('(%s, %s, %s + interval ''8 hours'', %s + interval ''9 hours'', 8, ''in_person'', NULL, %s, %s)',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('desk'), pg_temp.id('roomOld')),
        'AK010');
    PERFORM pg_temp.t_err('RM-i', 'AMB-01', 'Deactivating a room that still has a future scheduled class',
        app || format('UPDATE akoma.room SET is_active = false WHERE room_id = %s', pg_temp.id('roomA')), 'AK010');
    PERFORM pg_temp.t_ok('RM-j', 'AMB-01 control', 'Deactivating a room with no future class',
        app || format('UPDATE akoma.room SET is_active = false WHERE room_id = %s', pg_temp.id('roomB')));
    PERFORM pg_temp.t_err('RM-k', 'AMB-01, history', 'Deleting a room that has held a session (RESTRICT; app has no DELETE right)',
        format('SELECT akoma.set_actor_staff(%s); DELETE FROM akoma.room WHERE room_id = %s', pg_temp.id('desk'), pg_temp.id('roomA')),
        '*', 'fk_class_session_room');   -- 23001 on PostgreSQL 18, 23503 on 16/17: the constraint name is what matters
    PERFORM pg_temp.t_err('RM-l', 'C-02, AMB-01', 'Giving a class that has already started a room (history)',
        app || format('UPDATE akoma.class_session SET room_id = %s WHERE session_id = %s', pg_temp.id('roomB'), pg_temp.id('past')), 'AK003');
    PERFORM pg_temp.t_err('RM-m', 'AMB-01', 'Two rooms whose names differ only in case and spaces',
        app || 'INSERT INTO akoma.room (name) VALUES ('' p12 studio a '')', '23505', 'uq_room_name_ci');
END $$;

DO $$
BEGIN
    PERFORM pg_temp.t_eq('RM-n', 'AUD-01', 'Creating a room is audited, with the front desk as the actor',
        (SELECT action || ' by ' || changed_by_staff_id FROM akoma.audit_log
          WHERE entity_name = 'room' AND record_id = pg_temp.id('roomA') ORDER BY audit_id LIMIT 1),
        'insert by ' || pg_temp.id('desk'));
    PERFORM pg_temp.t_eq('RM-o', 'AMB-01, no invented data', 'Migrated sessions have no room recorded',
        (SELECT count(*)::text FROM akoma.class_session WHERE created_by_staff_id = pg_temp.id('sys') AND room_id IS NOT NULL), '0');
END $$;


-- ================================================================ booking rules
-- Fixture (day+50, studio time), each class with its own trainer at that time
-- so that only the MEMBER rule can be the reason for a refusal:
--   X 10:00-11:00 Comfort      Y 10:30-11:30 Daniel (overlaps X)
--   Z 11:00-12:00 Priscilla (back to back with X)
--   V 10:15-10:45 virtual, P12 Trainer      W 14:00-15:00 Priscilla
-- Members: mPlan (plan from today), mNone (no plan), mEnded (plan ended
-- yesterday), mBusy (booked into X and W).
DO $$
DECLARE v bigint; d date := current_date + 50;
    payg bigint := (SELECT plan_id FROM akoma.membership_plan WHERE plan_code = 'PAY_AS_YOU_GO');
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    INSERT INTO akoma.staff (full_name, role) VALUES ('P12 Trainer', 'general') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('t12', v);
    INSERT INTO akoma.trainer (trainer_id) VALUES (pg_temp.id('t12'));
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('yoga'), pg_temp.id('comfort'), (d + time '10:00') AT TIME ZONE 'Africa/Accra', (d + time '11:00') AT TIME ZONE 'Africa/Accra', 8, 'in_person', pg_temp.id('desk'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('X', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('yoga'), pg_temp.id('daniel'), (d + time '10:30') AT TIME ZONE 'Africa/Accra', (d + time '11:30') AT TIME ZONE 'Africa/Accra', 8, 'in_person', pg_temp.id('desk'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('Y', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('yoga'), pg_temp.id('priscilla'), (d + time '11:00') AT TIME ZONE 'Africa/Accra', (d + time '12:00') AT TIME ZONE 'Africa/Accra', 8, 'in_person', pg_temp.id('desk'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('Z', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, join_details, created_by_staff_id)
    VALUES (pg_temp.id('yoga'), pg_temp.id('t12'), (d + time '10:15') AT TIME ZONE 'Africa/Accra', (d + time '10:45') AT TIME ZONE 'Africa/Accra', 30, 'virtual', 'https://meet.test/p12v', pg_temp.id('desk'))
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('V', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('yoga'), pg_temp.id('priscilla'), (d + time '14:00') AT TIME ZONE 'Africa/Accra', (d + time '15:00') AT TIME ZONE 'Africa/Accra', 8, 'in_person', pg_temp.id('desk'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('W', v);

    INSERT INTO akoma.member (full_name, email) VALUES ('P12 Plan', 'p12.plan@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('mPlan', v);
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (v, payg, current_date, pg_temp.id('desk'));
    INSERT INTO akoma.member (full_name, email) VALUES ('P12 None', 'p12.none@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('mNone', v);
    INSERT INTO akoma.member (full_name, email) VALUES ('P12 Ended', 'p12.ended@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('mEnded', v);
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id) VALUES (v, payg, current_date - 30, current_date, pg_temp.id('desk'));
    INSERT INTO akoma.member (full_name, email) VALUES ('P12 Busy', 'p12.busy@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('mBusy', v);
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (v, payg, current_date, pg_temp.id('desk'));
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v, pg_temp.id('X'), pg_temp.id('desk')) RETURNING booking_id INTO v; PERFORM pg_temp.set_id('bBusyX', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('mBusy'), pg_temp.id('W'), pg_temp.id('desk'));
END $$;

DO $$
DECLARE
    app  text := 'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); ';
    book text := 'INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)';
BEGIN
    -- PLN-09 / AMB-15
    PERFORM pg_temp.t_err('BR-a', 'PLN-09, AMB-15', 'Front desk books a member who has NO plan',
        app || format(book, pg_temp.id('mNone'), pg_temp.id('Z'), pg_temp.id('desk')), 'AK012');
    PERFORM pg_temp.t_err('BR-b', 'PLN-09', 'Member whose plan ENDED (end date today, exclusive) books',
        app || format(book, pg_temp.id('mEnded'), pg_temp.id('Z'), pg_temp.id('desk')), 'AK012');
    PERFORM pg_temp.t_err('BR-c', 'PLN-09, AMB-30', 'Member with no plan books THEMSELVES online',
        format('SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_member(%1$s); INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id) VALUES (%1$s, %2$s, %1$s)',
               pg_temp.id('mNone'), pg_temp.id('Z')), 'AK012');
    PERFORM pg_temp.t_ok('BR-d', 'PLN-09 control', 'Member with a plan from today books',
        app || format(book, pg_temp.id('mPlan'), pg_temp.id('Z'), pg_temp.id('desk')));
    PERFORM pg_temp.t_ok('BR-e', 'PLN-09 control', 'Recording a plan first, then booking, in one transaction (PAY_AS_YOU_GO drop-in)',
        app || format('INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) '
                      'SELECT %s, plan_id, current_date, %s FROM akoma.membership_plan WHERE plan_code = ''PAY_AS_YOU_GO''; ', pg_temp.id('mNone'), pg_temp.id('desk'))
            || format(book, pg_temp.id('mNone'), pg_temp.id('Z'), pg_temp.id('desk')));
    PERFORM pg_temp.t_ok('BR-f', 'PLN-09 control', 'Legacy import (administrator as the system identity) is exempt: historical booking, no plan',
        format('SELECT akoma.set_actor_staff(%1$s); INSERT INTO akoma.booking (member_id, session_id, booked_at, booked_by_staff_id) VALUES (%2$s, %3$s, now() - interval ''1 day'', %1$s)',
               pg_temp.id('sys'), pg_temp.id('mNone'), pg_temp.id('Z')));

    -- AMB-46
    PERFORM pg_temp.t_err('BR-g', 'AMB-46', 'Member already in X (10:00-11:00) books Y (10:30-11:30)',
        app || format(book, pg_temp.id('mBusy'), pg_temp.id('Y'), pg_temp.id('desk')), 'AK013');
    PERFORM pg_temp.t_err('BR-h', 'AMB-46, VIR-01', 'Member already in in-person X books an overlapping VIRTUAL class (10:15-10:45)',
        app || format(book, pg_temp.id('mBusy'), pg_temp.id('V'), pg_temp.id('desk')), 'AK013');
    PERFORM pg_temp.t_ok('BR-i', 'AMB-46 control', 'Back to back: member in X (ends 11:00) books Z (starts 11:00)',
        app || format(book, pg_temp.id('mBusy'), pg_temp.id('Z'), pg_temp.id('desk')));
    PERFORM pg_temp.t_ok('BR-j', 'AMB-46 control', 'After cancelling the X booking, the member can book Y',
        app || format('UPDATE akoma.booking SET status = ''cancelled'', cancelled_by_staff_id = %s WHERE booking_id = %s; ', pg_temp.id('desk'), pg_temp.id('bBusyX'))
            || format(book, pg_temp.id('mBusy'), pg_temp.id('Y'), pg_temp.id('desk')));
    PERFORM pg_temp.t_ok('BR-k', 'AMB-46, AMB-28 control', 'A class the STUDIO cancelled does not block: X cancelled, then the member books Y',
        app || format('UPDATE akoma.class_session SET status = ''cancelled'', cancelled_by_staff_id = %s WHERE session_id = %s; ', pg_temp.id('desk'), pg_temp.id('X'))
            || format(book, pg_temp.id('mBusy'), pg_temp.id('Y'), pg_temp.id('desk')));
    PERFORM pg_temp.t_err('BR-l', 'AMB-46', 'Rescheduling W (member booked) onto X''s time, where the member is also booked',
        app || format('UPDATE akoma.class_session SET starts_at = (SELECT starts_at FROM akoma.class_session WHERE session_id = %1$s), '
                      'ends_at = (SELECT ends_at FROM akoma.class_session WHERE session_id = %1$s) WHERE session_id = %2$s',
                      pg_temp.id('X'), pg_temp.id('W')), 'AK013');
    PERFORM pg_temp.t_ok('BR-m', 'AMB-46 control', 'Rescheduling W by one hour (no clash) is still allowed',
        app || format('UPDATE akoma.class_session SET starts_at = starts_at + interval ''1 hour'', ends_at = ends_at + interval ''1 hour'' WHERE session_id = %s', pg_temp.id('W')));
END $$;

DO $$
BEGIN
    PERFORM pg_temp.t_eq('BR-n', 'PLN-09, no data change', 'Every seeded (migrated) booking still has a plan on its booking day',
        (SELECT count(*)::text FROM akoma.booking b
          WHERE b.legacy_booking_id IS NOT NULL
            AND NOT EXISTS (SELECT 1 FROM akoma.membership_period mp
                            WHERE mp.member_id = b.member_id
                              AND daterange(mp.start_date, mp.end_date, '[)') @> (b.booked_at AT TIME ZONE 'Africa/Accra')::date)),
        '0');
    PERFORM pg_temp.t_eq('BR-o', 'AMB-46, no data change', 'No seeded member holds two overlapping active bookings',
        (SELECT count(*)::text FROM akoma.booking a
           JOIN akoma.class_session sa ON sa.session_id = a.session_id
           JOIN akoma.booking b ON b.member_id = a.member_id AND b.booking_id > a.booking_id AND b.status = 'booked'
           JOIN akoma.class_session sb ON sb.session_id = b.session_id
          WHERE a.status = 'booked' AND a.legacy_booking_id IS NOT NULL
            AND tstzrange(sa.starts_at, sa.ends_at, '[)') && tstzrange(sb.starts_at, sb.ends_at, '[)')),
        '0');
END $$;


-- ================================================================ member delete
DO $$
DECLARE v bigint;
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    INSERT INTO akoma.member (full_name, email) VALUES ('P12 Mistake', 'p12.mistake@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('mMistake', v);
    INSERT INTO akoma.member (full_name, email) VALUES ('P12 Noted', 'p12.noted@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('mNoted', v);
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (v, 'goal', 'P12 goal', pg_temp.id('desk'));
    INSERT INTO akoma.member (full_name, email) VALUES ('P12 Gone', 'p12.gone@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('mAnon', v);
    UPDATE akoma.member SET status = 'anonymised', full_name = 'Anonymised member', email = NULL, phone = NULL WHERE member_id = v;
    INSERT INTO akoma.member (full_name, email) VALUES ('P12 Kept delete', 'p12.kept@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('mKept', v);
END $$;

DO $$
DECLARE
    app text := 'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); ';
    del text := 'DELETE FROM akoma.member WHERE member_id = %s';
BEGIN
    PERFORM pg_temp.t_ok('MD-a', 'AMB-47', 'App deletes a member created by mistake (no history)',
        app || format(del, pg_temp.id('mMistake')));
    PERFORM pg_temp.t_err('MD-b', 'AMB-47, BKG-08', 'App deletes Kwame Owusu (bookings and plan history)',
        app || format(del, (SELECT member_id FROM akoma.member WHERE email = 'kwame.o@example.com')), 'AK009');
    PERFORM pg_temp.t_err('MD-c', 'AMB-47', 'App deletes a member whose only history is a plan period',
        app || format(del, pg_temp.id('mPlan')), 'AK009');
    PERFORM pg_temp.t_err('MD-d', 'AMB-47, NOTE-02', 'App deletes a member whose only history is a note (the app cannot read notes; the rule can)',
        app || format(del, pg_temp.id('mNoted')), 'AK009');
    PERFORM pg_temp.t_err('MD-e', 'AMB-47, AMB-26', 'App deletes an anonymised member',
        app || format(del, pg_temp.id('mAnon')), 'AK009');
    PERFORM pg_temp.t_err('MD-f', 'AUD-08', 'Delete with no identifiable actor',
        'SET LOCAL ROLE akoma_app_role; ' || format(del, pg_temp.id('mMistake')), 'AK008');
END $$;

-- MD-g: the delete is kept here so its audit row can be read
DO $$
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    DELETE FROM akoma.member WHERE member_id = pg_temp.id('mKept');
    PERFORM pg_temp.t_eq('MD-g', 'AMB-47, AUD-01', 'The delete is audited: who, and the old row without personal details',
        (SELECT action || ' by ' || changed_by_staff_id || ', name kept in log: ' || (old_values ? 'full_name')::text
           FROM akoma.audit_log WHERE entity_name = 'member' AND record_id = pg_temp.id('mKept') AND action = 'delete'),
        'delete by ' || pg_temp.id('desk') || ', name kept in log: false');
END $$;

\ir ../system/_report.sql
