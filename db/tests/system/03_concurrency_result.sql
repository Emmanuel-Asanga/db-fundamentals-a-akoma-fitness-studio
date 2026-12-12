-- =====================================================================
-- Phase 9 · Activity 3 · Part B – concurrency: verdicts
-- db/tests/system/03_concurrency_result.sql         (akoma_verify only)
-- Run after all racers of all scenarios have finished.
-- Verdicts use the FINAL committed state of the database, not only what
-- each racer reported.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir _harness.sql

\echo
\echo '---- Race log (one row per connection) ----'
SELECT l.test_id, l.racer, l.mode, l.iso, l.stmt_result AS stmt, coalesce(l.sqlstate, '') AS sqlstate,
       l.effect_committed AS committed,
       to_char(l.stmt_started, 'HH24:MI:SS.MS') AS stmt_start,
       round(extract(epoch FROM l.stmt_finished - l.stmt_started) * 1000)::int AS stmt_ms,
       round(extract(epoch FROM l.stmt_started - s.released_at) * 1000)::int AS start_after_release_ms,
       left(coalesce(l.message, ''), 70) AS message
FROM p9cc.race_log l JOIN p9cc.scenario s USING (test_id)
ORDER BY l.test_id, l.stmt_started;

CREATE OR REPLACE FUNCTION pg_temp.cc_fill(p_test text) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT (SELECT count(*) FROM akoma.booking b WHERE b.session_id = c.session_id AND b.status = 'booked') || '/' || c.capacity
      FROM p9cc.scenario s JOIN akoma.class_session c USING (session_id) WHERE s.test_id = p_test $$;
CREATE OR REPLACE FUNCTION pg_temp.cc_over(p_test text) RETURNS boolean LANGUAGE sql STABLE AS $$
    SELECT (SELECT count(*) FROM akoma.booking b WHERE b.session_id = c.session_id AND b.status = 'booked') > c.capacity
      FROM p9cc.scenario s JOIN akoma.class_session c USING (session_id) WHERE s.test_id = p_test $$;
CREATE OR REPLACE FUNCTION pg_temp.cc_n(p_test text, p_where text) RETURNS int LANGUAGE plpgsql STABLE AS $$
DECLARE v int; BEGIN EXECUTE 'SELECT count(*) FROM p9cc.race_log WHERE test_id = $1 AND ' || p_where INTO v USING p_test; RETURN v; END $$;

DO $$
DECLARE sc record; v_spread numeric; v_min_wait numeric; v_n int; v_book text; v_other text;
BEGIN
    -- ---------- common checks for every scenario ----------
    FOR sc IN SELECT * FROM p9cc.scenario ORDER BY test_id LOOP
        v_n := pg_temp.cc_n(sc.test_id, 'true');
        PERFORM pg_temp.t_eq(sc.test_id || '.a', 'VR-17', sc.name || ': every racing connection ran and logged',
                             v_n::text, array_length(sc.modes, 1)::text);
        SELECT extract(epoch FROM max(stmt_started) - min(stmt_started)) INTO v_spread FROM p9cc.race_log WHERE test_id = sc.test_id;
        PERFORM pg_temp.rec(sc.test_id || '.b', 'VR-17', sc.name || ': statements genuinely overlapped (all started within the hold time ' || sc.hold_s || ' s)',
                            '< ' || sc.hold_s || ' s', round(v_spread * 1000) || ' ms between first and last start',
                            CASE WHEN v_spread IS NOT NULL AND v_spread < sc.hold_s THEN 'PASS' ELSE 'FAIL' END);
    END LOOP;

    -- ---------- CC-1: DQ-03 replayed: 2 connections, 1 place ----------
    PERFORM pg_temp.t_eq('CC-1.c', 'VR-17, NFR-04', 'dq03_replay: connections whose booking survived', pg_temp.cc_n('CC-1', 'effect_committed')::text, '1');
    PERFORM pg_temp.t_eq('CC-1.d', 'VR-17, NFR-04', 'dq03_replay: connections refused with AK001', pg_temp.cc_n('CC-1', 'sqlstate = ''AK001''')::text, '1');
    PERFORM pg_temp.t_eq('CC-1.e', 'VR-17, BR-01', 'dq03_replay: final fill (never above capacity)', pg_temp.cc_fill('CC-1'), '8/8');
    SELECT min(extract(epoch FROM stmt_finished - stmt_started)) INTO v_min_wait FROM p9cc.race_log WHERE test_id = 'CC-1' AND sqlstate = 'AK001';
    PERFORM pg_temp.rec('CC-1.f', 'VR-17', 'dq03_replay: the refused connection WAITED for the winner''s lock before counting',
                        '>= ' || 0.8 * 2.0 || ' s', coalesce(round(v_min_wait, 2) || ' s', 'no refused row'),
                        CASE WHEN v_min_wait >= 0.8 * 2.0 THEN 'PASS' ELSE 'FAIL' END);

    -- ---------- CC-2: 6 connections, 2 places ----------
    PERFORM pg_temp.t_eq('CC-2.c', 'VR-17, NFR-04', 'six_for_two: bookings that survived', pg_temp.cc_n('CC-2', 'effect_committed')::text, '2');
    PERFORM pg_temp.t_eq('CC-2.d', 'VR-17, NFR-04', 'six_for_two: connections refused with AK001', pg_temp.cc_n('CC-2', 'sqlstate = ''AK001''')::text, '4');
    PERFORM pg_temp.t_eq('CC-2.e', 'VR-17, BR-01', 'six_for_two: final fill', pg_temp.cc_fill('CC-2'), '5/5');
    SELECT min(extract(epoch FROM stmt_finished - stmt_started)) INTO v_min_wait FROM p9cc.race_log WHERE test_id = 'CC-2' AND sqlstate = 'AK001';
    PERFORM pg_temp.rec('CC-2.f', 'VR-17', 'six_for_two: every refused connection waited for a winner''s lock',
                        '>= ' || 0.8 * 1.5 || ' s', coalesce(round(v_min_wait, 2) || ' s', 'no refused row'),
                        CASE WHEN v_min_wait >= 0.8 * 1.5 THEN 'PASS' ELSE 'FAIL' END);

    -- ---------- CC-3: negative control ----------
    PERFORM pg_temp.rec('CC-3.c', 'VR-17 (harness check)',
        'negative_control: application-style check WITHOUT the database rule overbooks under the same harness',
        'overbooked (> 5) - proves the harness creates real concurrency',
        pg_temp.cc_fill('CC-3') || ' (' || pg_temp.cc_n('CC-3', 'effect_committed') || ' of 6 racers booked)',
        CASE WHEN pg_temp.cc_over('CC-3') THEN 'PASS' ELSE 'FAIL' END);

    -- ---------- CC-4: SERIALIZABLE ----------
    PERFORM pg_temp.t_eq('CC-4.c', 'VR-17, VR-19', 'serializable: bookings that survived', pg_temp.cc_n('CC-4', 'effect_committed')::text, '1');
    PERFORM pg_temp.t_eq('CC-4.d', 'VR-17, BR-01', 'serializable: final fill', pg_temp.cc_fill('CC-4'), '1/1');
    SELECT string_agg(CASE WHEN effect_committed THEN 'committed'
                           WHEN sqlstate IS NOT NULL THEN 'refused in statement [' || sqlstate || ']'
                           ELSE 'statement ok, COMMIT failed (serialization failure)' END, '; ' ORDER BY racer)
      INTO v_other FROM p9cc.race_log WHERE test_id = 'CC-4';
    PERFORM pg_temp.rec('CC-4.e', 'VR-19', 'serializable: how the loser was stopped (context)', 'AK001, 40001, or failed COMMIT', v_other, 'INFO');

    -- ---------- CC-5: lower capacity vs book last place ----------
    PERFORM pg_temp.t_eq('CC-5.c', 'VR-18, CAP-06', 'lower_vs_book: exactly ONE of (book, lower) took effect',
                         pg_temp.cc_n('CC-5', 'effect_committed')::text, '1');
    PERFORM pg_temp.t_eq('CC-5.d', 'VR-18, BR-01', 'lower_vs_book: active bookings never above the FINAL capacity',
                         (NOT pg_temp.cc_over('CC-5'))::text, 'true');
    SELECT string_agg(mode || ' ' || CASE WHEN effect_committed THEN 'won' ELSE 'refused [' || coalesce(sqlstate, '?') || ']' END, ', ' ORDER BY stmt_finished)
      INTO v_other FROM p9cc.race_log WHERE test_id = 'CC-5';
    PERFORM pg_temp.rec('CC-5.e', 'VR-18', 'lower_vs_book: loser refused with the matching rule (AK001 if booking lost, AK004 if lowering lost)',
                        'one won; other AK001 or AK004', v_other || ' -> fill ' || pg_temp.cc_fill('CC-5'),
                        CASE WHEN pg_temp.cc_n('CC-5', '(mode = ''book'' AND sqlstate = ''AK001'') OR (mode = ''lower'' AND sqlstate = ''AK004'')') = 1
                             THEN 'PASS' ELSE 'FAIL' END);

    -- ---------- CC-6: cancel vs book ----------
    PERFORM pg_temp.t_eq('CC-6.c', 'VR-15', 'cancel_vs_book: the cancellation took effect',
                         pg_temp.cc_n('CC-6', 'mode = ''cancel'' AND effect_committed')::text, '1');
    PERFORM pg_temp.t_eq('CC-6.d', 'VR-17, BR-01', 'cancel_vs_book: never above capacity',
                         (NOT pg_temp.cc_over('CC-6'))::text, 'true');
    SELECT CASE WHEN effect_committed THEN 'booking WON the freed place'
                ELSE 'booking refused [' || coalesce(sqlstate, '?') || '] - it counted before the cancellation committed' END
      INTO v_book FROM p9cc.race_log WHERE test_id = 'CC-6' AND mode = 'book';
    PERFORM pg_temp.rec('CC-6.e', 'VR-15', 'cancel_vs_book: what the concurrent booking saw (context)',
                        'either outcome is safe; a place is free only once the cancellation COMMITS',
                        v_book || ' -> fill ' || pg_temp.cc_fill('CC-6'), 'INFO');

    -- ---------- Global invariant ----------
    PERFORM pg_temp.t_eq('CC-G', 'VR-14, VR-17, BR-01', 'Sessions over capacity anywhere, EXCLUDING the negative-control session (triggers were off there)',
        (SELECT count(*)::text FROM akoma.class_session c
          WHERE c.session_id <> (SELECT session_id FROM p9cc.scenario WHERE test_id = 'CC-3')
            AND (SELECT count(*) FROM akoma.booking b WHERE b.session_id = c.session_id AND b.status = 'booked') > c.capacity), '0');
END $$;

\ir _report.sql
