-- =====================================================================
-- Phase 9 · Activity 3 · Part B – concurrency: setup
-- db/tests/system/03_concurrency_setup.sql          (akoma_verify only)
--
-- Creates schema p9cc (test-only) with one class session per scenario,
-- pre-booked places, one member per racing connection, and the function
-- p9cc.race_step() that each racing connection runs.
--
-- Scenarios (all racers are released at the same instant by a barrier):
--   CC-1 dq03_replay      capacity 8, 7 booked, 2 connections want the last place      (DQ-03 replayed)
--   CC-2 six_for_two      capacity 5, 3 booked, 6 connections want the last 2 places
--   CC-3 negative_control same as CC-2, but an APPLICATION-STYLE check (count, then insert)
--                         with the database triggers switched off. Expected to OVERBOOK:
--                         proves the harness really produces overlapping transactions.
--   CC-4 serializable     capacity 1, 0 booked, 2 connections under SERIALIZABLE
--   CC-5 lower_vs_book    capacity 4, 3 booked: one connection books the last place while
--                         another lowers the capacity to 3
--   CC-6 cancel_vs_book   capacity 2, 2 booked: one connection cancels a booking while
--                         another tries to book
-- =====================================================================
\set ON_ERROR_STOP 1
\ir ../_room_helper.sql
DO $$ BEGIN
    IF current_database() <> 'akoma_verify' THEN
        RAISE EXCEPTION 'Refusing to run in database "%"', current_database();
    END IF;
END $$;

DROP SCHEMA IF EXISTS p9cc CASCADE;
CREATE SCHEMA p9cc;

CREATE TABLE p9cc.scenario (
    test_id     text PRIMARY KEY,
    name        text NOT NULL UNIQUE,
    capacity    int  NOT NULL,
    prebooked   int  NOT NULL,
    modes       text[] NOT NULL,          -- action of racer 1..n
    iso         text NOT NULL,
    hold_s      numeric NOT NULL,         -- each racer keeps its transaction open this long after its statement
    lock_key    int  NOT NULL UNIQUE,     -- advisory-lock barrier
    session_id  bigint,
    staff_id    bigint,
    cancel_booking_id bigint,             -- CC-6: the booking the "cancel" racer cancels
    released_at timestamptz               -- set by the controller when the barrier opens
);
CREATE TABLE p9cc.racer (
    test_id   text REFERENCES p9cc.scenario,
    racer     int,
    member_id bigint NOT NULL,
    PRIMARY KEY (test_id, racer)
);
CREATE TABLE p9cc.race_log (
    test_id       text,
    racer         int,
    mode          text,
    iso           text,
    stmt_result   text,                   -- ok / error, as seen inside the transaction
    sqlstate      text,
    message       text,
    stmt_started  timestamptz,
    stmt_finished timestamptz,
    effect_committed boolean,             -- checked AFTER the transaction ended: did its change survive?
    logged_at     timestamptz DEFAULT clock_timestamp()
);

INSERT INTO p9cc.scenario (test_id, name, capacity, prebooked, modes, iso, hold_s, lock_key) VALUES
 ('CC-1', 'dq03_replay',      8, 7, ARRAY['book','book'],                               'READ COMMITTED', 2.0, 900301),
 ('CC-2', 'six_for_two',      5, 3, ARRAY['book','book','book','book','book','book'],   'READ COMMITTED', 1.5, 900302),
 ('CC-3', 'negative_control', 5, 3, ARRAY['naive','naive','naive','naive','naive','naive'], 'READ COMMITTED', 1.5, 900303),
 ('CC-4', 'serializable',     1, 0, ARRAY['book','book'],                               'SERIALIZABLE',   1.5, 900304),
 ('CC-5', 'lower_vs_book',    4, 3, ARRAY['book','lower'],                              'READ COMMITTED', 1.5, 900305),
 ('CC-6', 'cancel_vs_book',   2, 2, ARRAY['cancel','book'],                             'READ COMMITTED', 1.5, 900306);

-- Fixtures: one session per scenario (different days, same trainer, so no overlap)
DO $$
DECLARE v bigint; v_mgr bigint; v_tr bigint; v_type bigint; sc record; i int; d int := 20;
BEGIN
    PERFORM akoma.set_actor_staff((SELECT staff_id FROM akoma.staff WHERE role = 'system'));
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9CC Desk', 'front_desk') RETURNING staff_id INTO v_mgr;
    PERFORM akoma.set_actor_staff(v_mgr);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9CC Trainer', 'general') RETURNING staff_id INTO v_tr;
    INSERT INTO akoma.trainer (trainer_id) VALUES (v_tr);
    INSERT INTO akoma.class_type (name) VALUES ('P9CC Race') RETURNING class_type_id INTO v_type;

    FOR sc IN SELECT * FROM p9cc.scenario ORDER BY test_id LOOP
        d := d + 1;
        INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
        VALUES (v_type, v_tr, now() + make_interval(days => d), now() + make_interval(days => d, hours => 1), sc.capacity, 'in_person', v_mgr, pg_temp.room())
        RETURNING session_id INTO v;
        UPDATE p9cc.scenario SET session_id = v, staff_id = v_mgr WHERE test_id = sc.test_id;
        -- pre-booked places
        FOR i IN 1..sc.prebooked LOOP
            INSERT INTO akoma.member (full_name, email) VALUES ('P9CC ' || sc.test_id || ' pre ' || i, lower(sc.test_id) || '.pre' || i || '@verify.test') RETURNING member_id INTO v;
            INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)   -- PLN-09 (AK012)
            VALUES (v, (SELECT plan_id FROM akoma.membership_plan WHERE plan_code = 'PAY_AS_YOU_GO'), current_date, v_mgr);
            INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id)
            VALUES (v, (SELECT session_id FROM p9cc.scenario WHERE test_id = sc.test_id), v_mgr);
        END LOOP;
        -- one member per racer
        FOR i IN 1..array_length(sc.modes, 1) LOOP
            INSERT INTO akoma.member (full_name, email) VALUES ('P9CC ' || sc.test_id || ' racer ' || i, lower(sc.test_id) || '.r' || i || '@verify.test') RETURNING member_id INTO v;
            INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)   -- PLN-09 (AK012)
            VALUES (v, (SELECT plan_id FROM akoma.membership_plan WHERE plan_code = 'PAY_AS_YOU_GO'), current_date, v_mgr);
            INSERT INTO p9cc.racer VALUES (sc.test_id, i, v);
        END LOOP;
    END LOOP;
    -- CC-6: the cancel racer cancels the first pre-booked place
    UPDATE p9cc.scenario s SET cancel_booking_id =
        (SELECT min(b.booking_id) FROM akoma.booking b WHERE b.session_id = s.session_id)
     WHERE s.test_id = 'CC-6';
END $$;

-- ---------------------------------------------------------------------
-- What one racing connection does (called inside the racer's transaction).
-- Never raises: returns the outcome as seen inside the transaction.
-- ---------------------------------------------------------------------
CREATE FUNCTION p9cc.race_step(p_test text, p_racer int,
                               OUT result text, OUT state text, OUT message text, OUT t0 text, OUT t1 text)
LANGUAGE plpgsql AS $$
DECLARE sc p9cc.scenario; v_member bigint; v_mode text; v_n int; v_t0 timestamptz;
BEGIN
    SELECT * INTO sc FROM p9cc.scenario WHERE test_id = p_test;
    SELECT member_id INTO v_member FROM p9cc.racer WHERE test_id = p_test AND racer = p_racer;
    v_mode := sc.modes[p_racer];
    PERFORM akoma.set_actor_staff(sc.staff_id);
    v_t0 := clock_timestamp();
    BEGIN
        IF v_mode = 'book' THEN
            INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (v_member, sc.session_id, sc.staff_id);
        ELSIF v_mode = 'naive' THEN
            -- NEGATIVE CONTROL: what an application would do without the database rule.
            -- Triggers off for this transaction only (superuser, throw-away DB).
            PERFORM set_config('session_replication_role', 'replica', true);
            SELECT count(*) INTO v_n FROM akoma.booking WHERE session_id = sc.session_id AND status = 'booked';
            PERFORM pg_sleep(0.5);            -- the gap between "check" and "act" that every application has
            IF v_n < sc.capacity THEN
                INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id, booked_at) VALUES (v_member, sc.session_id, sc.staff_id, now());
            ELSE
                RAISE EXCEPTION 'application check: full (% of %)', v_n, sc.capacity USING ERRCODE = 'P9FUL';
            END IF;
        ELSIF v_mode = 'lower' THEN
            UPDATE akoma.class_session SET capacity = capacity - 1 WHERE session_id = sc.session_id;
        ELSIF v_mode = 'cancel' THEN
            UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = sc.staff_id
             WHERE booking_id = sc.cancel_booking_id;
        END IF;
        result := 'ok'; state := ''; message := '';
    EXCEPTION WHEN OTHERS THEN
        GET STACKED DIAGNOSTICS state = RETURNED_SQLSTATE, message = MESSAGE_TEXT;
        result := 'error';
    END;
    t0 := v_t0::text;
    t1 := clock_timestamp()::text;
END $$;

-- Did this racer's change survive its transaction? (called after COMMIT)
CREATE FUNCTION p9cc.effect_committed(p_test text, p_racer int) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT CASE s.modes[p_racer]
        WHEN 'book'   THEN EXISTS (SELECT 1 FROM akoma.booking b WHERE b.session_id = s.session_id AND b.status = 'booked'
                                    AND b.member_id = (SELECT member_id FROM p9cc.racer r WHERE r.test_id = p_test AND r.racer = p_racer))
        WHEN 'naive'  THEN EXISTS (SELECT 1 FROM akoma.booking b WHERE b.session_id = s.session_id AND b.status = 'booked'
                                    AND b.member_id = (SELECT member_id FROM p9cc.racer r WHERE r.test_id = p_test AND r.racer = p_racer))
        WHEN 'lower'  THEN (SELECT c.capacity < s.capacity FROM akoma.class_session c WHERE c.session_id = s.session_id)
        WHEN 'cancel' THEN (SELECT b.status = 'cancelled' FROM akoma.booking b WHERE b.booking_id = s.cancel_booking_id)
    END
    FROM p9cc.scenario s WHERE s.test_id = p_test
$$;

SELECT s.test_id, s.name, s.iso, array_length(s.modes, 1) AS racers, s.modes, s.session_id,
       (SELECT count(*) FROM akoma.booking b WHERE b.session_id = s.session_id AND b.status = 'booked') || '/' || s.capacity AS start_fill
FROM p9cc.scenario s ORDER BY s.test_id;
