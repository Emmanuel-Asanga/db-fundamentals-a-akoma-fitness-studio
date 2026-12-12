-- =====================================================================
-- Phase 9 · Activity 3 · barrier controller (one per scenario)
-- psql -v test_id=CC-1 -v lock_key=900301 -v racers=2 -f 03_controller.sql
-- Holds an exclusive advisory lock; every racer blocks on it. When ALL
-- racers are waiting, the lock is released and they start together.
-- =====================================================================
\set ON_ERROR_STOP 1
SELECT pg_advisory_lock(:lock_key);
\echo 'controller' :test_id ': barrier closed, waiting for' :racers 'racers'
SELECT set_config('p9.lock_key', :'lock_key', false), set_config('p9.racers', :'racers', false) \gset
DO $$
DECLARE v_wait int; v_deadline timestamptz := clock_timestamp() + interval '90 seconds';
BEGIN
    LOOP
        SELECT count(*) INTO v_wait FROM pg_locks
         WHERE locktype = 'advisory' AND NOT granted
           AND database = (SELECT oid FROM pg_database WHERE datname = current_database())
           AND objid = current_setting('p9.lock_key')::int;
        EXIT WHEN v_wait >= current_setting('p9.racers')::int;
        IF clock_timestamp() > v_deadline THEN
            RAISE EXCEPTION 'barrier timeout: only % of % racers arrived in 90 s', v_wait, current_setting('p9.racers');
        END IF;
        PERFORM pg_sleep(0.05);
    END LOOP;
END $$;
UPDATE p9cc.scenario SET released_at = clock_timestamp() WHERE test_id = :'test_id';
SELECT pg_advisory_unlock(:lock_key);
\echo 'controller' :test_id ': barrier OPEN'
