-- =====================================================================
-- db/tests/system/11_consistency_retests.sql       (akoma_verify only)
-- Retests for the cross-project consistency audit (2026-12-12).
--
--   C02-*  a class that has started is history: its class type, trainer,
--          times, capacity and delivery cannot change; a future session
--          cannot be moved into the past (AK003). Controls: rescheduling a
--          future class, cancelling a started class and the legacy import
--          still work; Q2 is unchanged after every refused attempt.
--   C05-*  the database stamps class_session.cancelled_at (like bookings);
--          only the legacy import keeps the historical time it supplies.
--
-- Needs the seeded build (run_seed.sql). Every probe runs in a savepoint
-- and is undone; fixture rows are named P9C ... and stay in the throw-away
-- akoma_verify, which the runner drops.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir ../system/_harness.sql
\set ON_ERROR_STOP 0

DO $$
DECLARE v bigint;
BEGIN
    PERFORM pg_temp.set_id('sys',  (SELECT staff_id FROM akoma.staff WHERE role = 'system'));
    PERFORM pg_temp.set_id('desk', (SELECT staff_id FROM akoma.staff WHERE full_name = 'Esi (front desk)'));
    PERFORM pg_temp.set_id('own',  (SELECT staff_id FROM akoma.staff WHERE full_name = 'Owner (name not recorded)'));
    PERFORM pg_temp.set_id('daniel', (SELECT staff_id FROM akoma.staff WHERE full_name = 'Daniel K.'));
    PERFORM pg_temp.set_id('comfort', (SELECT staff_id FROM akoma.staff WHERE full_name = 'Comfort A.'));
    -- the seeded Strength class of 2025-02-07 12:00 (Priscilla O., 8/8): history
    PERFORM pg_temp.set_id('past', (SELECT cs.session_id FROM akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id)
                                    WHERE ct.name = 'Strength' AND cs.starts_at = TIMESTAMP '2025-02-07 12:00' AT TIME ZONE 'Africa/Accra'));
    PERFORM pg_temp.set_id('yoga', (SELECT class_type_id FROM akoma.class_type WHERE name = 'Yoga'));
    -- a future session created by the front desk
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('yoga'), pg_temp.id('comfort'), now() + interval '30 days', now() + interval '30 days 1 hour', 6, 'in_person', pg_temp.id('desk'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('future', v);
END $$;

-- Q2 as delivered (February bookings per trainer), used as a before/after check
CREATE OR REPLACE FUNCTION pg_temp.q2() RETURNS text LANGUAGE sql STABLE AS $$
    SELECT string_agg(s.full_name || ' ' || n, ', ' ORDER BY n DESC, s.full_name)
    FROM (SELECT tr.trainer_id, count(b.booking_id) AS n
          FROM akoma.trainer tr
          LEFT JOIN akoma.class_session cs ON cs.trainer_id = tr.trainer_id
                AND cs.starts_at >= TIMESTAMP '2025-02-01' AT TIME ZONE 'Africa/Accra'
                AND cs.starts_at <  TIMESTAMP '2025-03-01' AT TIME ZONE 'Africa/Accra'
          LEFT JOIN akoma.booking b ON b.session_id = cs.session_id AND b.status = 'booked'
          GROUP BY tr.trainer_id) x
    JOIN akoma.staff s ON s.staff_id = x.trainer_id
    WHERE s.full_name IN ('Comfort A.', 'Daniel K.', 'Priscilla O.')   -- the seeded trainers; other suites add test trainers
$$;

-- ---------------------------------------------------------------- C-02
DO $$
DECLARE app text := 'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); ';
BEGIN
    PERFORM pg_temp.t_eq('C02-0', 'BQ2 baseline', 'Q2 before any attempt', pg_temp.q2(),
        'Comfort A. 44, Daniel K. 27, Priscilla O. 20');
    PERFORM pg_temp.t_err('C02-a', 'C-02, BQ2', 'App moves a held class to another trainer',
        app || format('UPDATE akoma.class_session SET trainer_id = %s WHERE session_id = %s', pg_temp.id('daniel'), pg_temp.id('past')), 'AK003');
    PERFORM pg_temp.t_err('C02-b', 'C-02, BQ1', 'App raises the capacity of a held class (would change its occupancy %)',
        app || format('UPDATE akoma.class_session SET capacity = 20 WHERE session_id = %s', pg_temp.id('past')), 'AK003');
    PERFORM pg_temp.t_err('C02-c', 'C-02', 'App moves a held class by three hours',
        app || format('UPDATE akoma.class_session SET starts_at = starts_at + interval ''3 hours'', ends_at = ends_at + interval ''3 hours'' WHERE session_id = %s', pg_temp.id('past')), 'AK003');
    PERFORM pg_temp.t_err('C02-d', 'C-02', 'App turns a held in-person class into a virtual one',
        app || format('UPDATE akoma.class_session SET delivery_mode = ''virtual'', join_details = ''https://x.test'' WHERE session_id = %s', pg_temp.id('past')), 'AK003');
    PERFORM pg_temp.t_err('C02-e', 'C-02', 'App changes the class type of a held class',
        app || format('UPDATE akoma.class_session SET class_type_id = %s WHERE session_id = %s', pg_temp.id('yoga'), pg_temp.id('past')), 'AK003');
    PERFORM pg_temp.t_err('C02-f', 'C-02', 'App moves a FUTURE class into the past',
        app || format('UPDATE akoma.class_session SET starts_at = now() - interval ''2 days'', ends_at = now() - interval ''2 days'' + interval ''1 hour'' WHERE session_id = %s', pg_temp.id('future')), 'AK003');
    PERFORM pg_temp.t_eq('C02-g', 'BQ2 control', 'Q2 unchanged after the refused attempts', pg_temp.q2(),
        'Comfort A. 44, Daniel K. 27, Priscilla O. 20');
    -- controls: what must still work
    PERFORM pg_temp.t_ok('C02-h', 'AMB-40 control', 'App reschedules a FUTURE class (+1 h, capacity 8, other trainer)',
        app || format('UPDATE akoma.class_session SET starts_at = starts_at + interval ''1 hour'', ends_at = ends_at + interval ''1 hour'', capacity = 8, trainer_id = %s WHERE session_id = %s', pg_temp.id('daniel'), pg_temp.id('future')));
    PERFORM pg_temp.t_ok('C02-i', 'SCH-05 control', 'App cancels a class that has started (status only)',
        app || format('UPDATE akoma.class_session SET status = ''cancelled'', cancelled_at = now(), cancelled_by_staff_id = %s WHERE session_id = %s', pg_temp.id('desk'), pg_temp.id('past')));
    PERFORM pg_temp.t_ok('C02-j', 'Q3 control', 'Administrator as Legacy import corrects a held class (migration exemption)',
        format('SELECT akoma.set_actor_staff(%s); UPDATE akoma.class_session SET capacity = 9 WHERE session_id = %s', pg_temp.id('sys'), pg_temp.id('past')));
    PERFORM pg_temp.t_err('C02-k', 'C-02', 'Owner (not the legacy import) is refused too: the rule is not role-based',
        format('SELECT akoma.set_actor_staff(%s); UPDATE akoma.class_session SET capacity = 9 WHERE session_id = %s', pg_temp.id('own'), pg_temp.id('past')), 'AK003');
END $$;

-- ---------------------------------------------------------------- C-05
DO $$
DECLARE v_at timestamptz; v_now timestamptz := now();
        -- ids read before SET ROLE: the app role cannot call pg_temp helpers
        v_desk bigint := pg_temp.id('desk'); v_sys bigint := pg_temp.id('sys');
        v_future bigint := pg_temp.id('future'); v_past bigint := pg_temp.id('past');
BEGIN
    -- app cancels the future class and tries to back-date the cancellation
    BEGIN
        SET LOCAL ROLE akoma_app_role;
        PERFORM akoma.set_actor_staff(v_desk);
        UPDATE akoma.class_session SET status = 'cancelled', cancelled_at = TIMESTAMPTZ '2020-01-01 00:00+00', cancelled_by_staff_id = v_desk
         WHERE session_id = v_future;
        SELECT cancelled_at INTO v_at FROM akoma.class_session WHERE session_id = v_future;
        RAISE EXCEPTION 'undo' USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
    END;
    PERFORM pg_temp.t_eq('C05-a', 'C-05, OBS-16', 'App supplies cancelled_at = 2020-01-01: the database stores its own time',
        CASE WHEN v_at = v_now THEN 'stamped: now()' ELSE 'stored ' || v_at::text END, 'stamped: now()');
    v_at := NULL;
    BEGIN
        SET LOCAL ROLE akoma_app_role;
        PERFORM akoma.set_actor_staff(v_desk);
        UPDATE akoma.class_session SET status = 'cancelled', cancelled_at = now() + interval '5 days', cancelled_by_staff_id = v_desk
         WHERE session_id = v_future;
        SELECT cancelled_at INTO v_at FROM akoma.class_session WHERE session_id = v_future;
        RAISE EXCEPTION 'undo' USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
    END;
    PERFORM pg_temp.t_eq('C05-b', 'C-05', 'App supplies a FUTURE cancellation time: also replaced by now()',
        CASE WHEN v_at = v_now THEN 'stamped: now()' ELSE 'stored ' || v_at::text END, 'stamped: now()');
    -- control: the legacy import keeps the historical time it supplies
    v_at := NULL;
    BEGIN
        PERFORM akoma.set_actor_staff(v_sys);
        UPDATE akoma.class_session SET status = 'cancelled', cancelled_at = TIMESTAMP '2025-02-06 09:00' AT TIME ZONE 'Africa/Accra', cancelled_by_staff_id = v_sys
         WHERE session_id = v_past;
        SELECT cancelled_at INTO v_at FROM akoma.class_session WHERE session_id = v_past;
        RAISE EXCEPTION 'undo' USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
    END;
    PERFORM pg_temp.t_eq('C05-c', 'Q3 control', 'Legacy import keeps the historical cancellation time it supplies',
        to_char(v_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI'), '2025-02-06 09:00');
END $$;
\ir ../system/_report.sql
