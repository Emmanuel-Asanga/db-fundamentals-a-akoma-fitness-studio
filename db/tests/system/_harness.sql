-- =====================================================================
-- Phase 9 shared test harness (included with \ir by Activity 3 onwards)
-- Session-level temp tables, so scripts may use several transactions.
--   p9_id      named ids of fixture rows      -> pg_temp.id('name')
--   p9_result  one row per test               -> printed by \ir _report.sql
-- Helpers record PASS / FAIL and never stop the script; each statement under
-- test runs in its own savepoint. Call them with PERFORM inside DO blocks
-- (keeps the log free of empty result sets).
-- =====================================================================
DO $$ BEGIN
    IF current_database() <> 'akoma_verify' THEN
        RAISE EXCEPTION 'Refusing to run in database "%": Phase 9 tests run only in akoma_verify', current_database();
    END IF;
END $$;

CREATE TEMP TABLE IF NOT EXISTS p9_id (k text PRIMARY KEY, v bigint NOT NULL);
CREATE TEMP TABLE IF NOT EXISTS p9_result (
    seq          int GENERATED ALWAYS AS IDENTITY,
    test_id      text NOT NULL,
    req          text NOT NULL,
    description  text NOT NULL,
    expected     text NOT NULL,
    actual       text NOT NULL,
    status       text NOT NULL CHECK (status IN ('PASS', 'FAIL', 'REVIEW', 'INFO'))
);

CREATE OR REPLACE FUNCTION pg_temp.id(p_key text) RETURNS bigint LANGUAGE sql STABLE AS
$$ SELECT v FROM pg_temp.p9_id WHERE k = p_key $$;

CREATE OR REPLACE FUNCTION pg_temp.set_id(p_key text, p_v bigint) RETURNS void LANGUAGE sql AS
$$ INSERT INTO pg_temp.p9_id VALUES (p_key, p_v) ON CONFLICT (k) DO UPDATE SET v = EXCLUDED.v $$;

-- A new, uniquely named active room (AMB-01: a new scheduled in-person session
-- must name a room, and overlapping sessions cannot share one, so fixtures
-- take a fresh room for each in-person session). Creating a room is audited:
-- if no actor is set, it acts as an active manager for this one insert and
-- then restores the caller's actor settings unchanged.
\ir ../_room_helper.sql

CREATE OR REPLACE FUNCTION pg_temp.rec(p_id text, p_req text, p_descr text, p_exp text, p_act text, p_status text)
RETURNS void LANGUAGE sql AS
$$ INSERT INTO pg_temp.p9_result (test_id, req, description, expected, actual, status)
   VALUES (p_id, p_req, p_descr, p_exp, left(coalesce(p_act, '<NULL>'), 160), p_status) $$;

-- Statement must FAIL with SQLSTATE p_state ('*' = any). Optional: the named
-- constraint that must have fired. Always undone.
CREATE OR REPLACE FUNCTION pg_temp.t_err(p_id text, p_req text, p_descr text, p_sql text, p_state text, p_constraint text DEFAULT NULL)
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
    ELSIF (v_state = p_state OR p_state = '*') AND (p_constraint IS NULL OR v_con = p_constraint) THEN
        PERFORM pg_temp.rec(p_id, p_req, p_descr, v_exp, 'rejected [' || v_state || '] ' || v_msg, 'PASS');
    ELSE
        PERFORM pg_temp.rec(p_id, p_req, p_descr, v_exp,
                            'rejected [' || v_state || ']' || coalesce(' by ' || nullif(v_con, ''), '') || ' ' || v_msg, 'FAIL');
    END IF;
END $$;

-- Statement must SUCCEED. p_keep = false undoes it afterwards.
CREATE OR REPLACE FUNCTION pg_temp.t_ok(p_id text, p_req text, p_descr text, p_sql text, p_keep boolean DEFAULT false)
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
        PERFORM pg_temp.rec(p_id, p_req, p_descr, 'accepted', 'accepted' || CASE WHEN p_keep THEN ' (kept)' ELSE ' (undone)' END, 'PASS');
    ELSE
        PERFORM pg_temp.rec(p_id, p_req, p_descr, 'accepted', 'rejected [' || v_state || '] ' || v_msg, 'FAIL');
    END IF;
END $$;

CREATE OR REPLACE FUNCTION pg_temp.t_eq(p_id text, p_req text, p_descr text, p_actual text, p_expected text)
RETURNS void LANGUAGE sql AS
$$ SELECT pg_temp.rec(p_id, p_req, p_descr, p_expected, coalesce(p_actual, '<NULL>'),
                      CASE WHEN p_actual IS NOT DISTINCT FROM p_expected THEN 'PASS' ELSE 'FAIL' END) $$;

-- Active (status = booked) bookings / capacity of one session, as 'n/cap'
CREATE OR REPLACE FUNCTION pg_temp.fill(p_session bigint) RETURNS text LANGUAGE sql STABLE AS
$$ SELECT (SELECT count(*) FROM akoma.booking b WHERE b.session_id = s.session_id AND b.status = 'booked') || '/' || s.capacity
     FROM akoma.class_session s WHERE s.session_id = p_session $$;
