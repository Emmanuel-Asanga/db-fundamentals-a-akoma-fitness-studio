-- =====================================================================
-- db/tests/system/12_review_fixes_tests.sql       (akoma_verify only)
-- Tests for the changes made after the grading review (2026-12-12,
-- MODEL.md section 17):
--
--   RM-*   rooms: a room is never booked twice; only in-person sessions
--          have a room; inactive rooms; history (AMB-01)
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
    -- a second future session, no room yet (Daniel, same time)
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
    VALUES (pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0 + interval '1 hour', 8, 'in_person', pg_temp.id('desk'))
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('sNoRoom', v);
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
    PERFORM pg_temp.t_ok('RM-d', 'AMB-01 control', 'Same time, NO room recorded (NULL never conflicts)',
        app || ins || format('(%s, %s, %s, %s + interval ''1 hour'', 8, ''in_person'', NULL, %s, NULL)',
            pg_temp.id('yoga'), pg_temp.id('priscilla'), t0, t0, pg_temp.id('desk')));
    PERFORM pg_temp.t_err('RM-e', 'AMB-01, VIR-04', 'A VIRTUAL class given a room',
        app || ins || format('(%s, %s, %s + interval ''5 hours'', %s + interval ''6 hours'', 8, ''virtual'', ''https://meet.test/p12'', %s, %s)',
            pg_temp.id('yoga'), pg_temp.id('daniel'), t0, t0, pg_temp.id('desk'), pg_temp.id('roomB')),
        '23514', 'ck_class_session_room_only_in_person');
    PERFORM pg_temp.t_err('RM-f', 'AMB-01', 'Moving a session INTO a room that is taken at that time (UPDATE room_id)',
        app || format('UPDATE akoma.class_session SET room_id = %s WHERE session_id = %s', pg_temp.id('roomA'), pg_temp.id('sNoRoom')),
        '23P01', 'ex_class_session_room_no_overlap');
    PERFORM pg_temp.t_ok('RM-g', 'AMB-01 control', 'Cancelling the class frees its room for another class at that time',
        app || format('UPDATE akoma.class_session SET status = ''cancelled'', cancelled_at = now(), cancelled_by_staff_id = %1$s WHERE session_id = %2$s; '
                      'UPDATE akoma.class_session SET room_id = %3$s WHERE session_id = %4$s',
                      pg_temp.id('desk'), pg_temp.id('sA'), pg_temp.id('roomA'), pg_temp.id('sNoRoom')));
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

\ir ../system/_report.sql
