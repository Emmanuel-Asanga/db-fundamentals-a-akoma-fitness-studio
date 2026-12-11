-- =====================================================================
-- Phase 9 · Activity 3 · one racing connection
-- psql -v test_id=CC-1 -v racer=1 -v lock_key=900301 -v "iso=READ COMMITTED" -v hold=2.0 -f 03_racer.sql
-- 1. waits at the barrier (outside any transaction)
-- 2. BEGIN at the scenario's isolation level, does ONE action, keeps the
--    transaction open for :hold seconds (so others must wait for its locks)
-- 3. COMMIT (may itself fail under SERIALIZABLE - that is a valid outcome)
-- 4. logs what it saw AND, separately, whether its change really survived
-- ON_ERROR_STOP is off on purpose: a refused booking is an expected outcome.
-- =====================================================================
\set ON_ERROR_STOP 0
\set r_result 'not run'
\set r_state ''
\set r_message ''
\set r_t0 ''
\set r_t1 ''
SELECT pg_advisory_lock_shared(:lock_key);
SELECT pg_advisory_unlock_shared(:lock_key);
BEGIN ISOLATION LEVEL :iso;
SELECT result AS r_result, state AS r_state, message AS r_message, t0 AS r_t0, t1 AS r_t1
FROM p9cc.race_step(:'test_id', :racer) \gset
SELECT pg_sleep(:hold);
COMMIT;
INSERT INTO p9cc.race_log (test_id, racer, mode, iso, stmt_result, sqlstate, message, stmt_started, stmt_finished, effect_committed)
SELECT :'test_id', :racer, s.modes[:racer], :'iso', :'r_result', nullif(:'r_state', ''), nullif(:'r_message', ''),
       nullif(:'r_t0', '')::timestamptz, nullif(:'r_t1', '')::timestamptz, p9cc.effect_committed(:'test_id', :racer)
FROM p9cc.scenario s WHERE s.test_id = :'test_id';
\echo 'racer' :test_id :racer ':' :r_result :r_state :r_message
