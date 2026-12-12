-- =====================================================================
-- 009_trainer_race_lock.sql  (one-off, for databases built before it)
-- OBS-22 (evaluation issue 7, 2026-12-12): deactivating a trainer and
-- scheduling a session for them at the same moment could both succeed,
-- leaving an inactive trainer with a future scheduled session.
-- db/tests/system/13_trainer_deactivation_race.sh showed it in both orders.
-- The fix: the session rule takes a SHARED advisory lock on the trainer
-- (key space 2201) and the deactivation guard an EXCLUSIVE one, so one of
-- the two operations waits for the other and is then refused with AK010.
-- Advisory locks need no table privilege: the application stays read-only
-- on trainer and staff (D-03).
-- A fresh build does NOT need this: db/schema/16_history_rules.sql already
-- contains the same two functions. They are copied from there unchanged
-- (checked by db/tests/system/08_fingerprint.sql). No table, row, trigger
-- or privilege changes.
-- Needs 008_review_fixes.sql to have been applied first.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/009_trainer_race_lock.sql
-- One transaction: if anything fails, nothing is changed. Refuses to run twice.
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF to_regclass('akoma.room') IS NULL THEN
        RAISE EXCEPTION 'Apply db/dev_changes/008_review_fixes.sql to database % first', current_database();
    END IF;
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
               WHERE n.nspname = 'akoma' AND p.proname = 'trg_class_session_trainer_available'
                 AND p.prosrc LIKE '%pg_advisory_xact_lock_shared(2201%') THEN
        RAISE EXCEPTION '009_trainer_race_lock.sql has already been applied to database %', current_database();
    END IF;
END
$guard$;

-- ---------------- as in 16_history_rules.sql ----------------
CREATE OR REPLACE FUNCTION akoma.trg_class_session_trainer_available()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_legacy boolean;
BEGIN
    IF NEW.status <> 'scheduled' THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.trainer_id IS NOT DISTINCT FROM OLD.trainer_id THEN
        RETURN NEW;
    END IF;
    v_legacy := akoma.is_legacy_import_staff(
                    CASE WHEN TG_OP = 'INSERT' THEN NEW.created_by_staff_id
                         ELSE akoma.current_actor_staff_id() END);
    -- OBS-22 (2026-12-12): without a lock, deactivating the trainer at the same
    -- moment could also pass, leaving an inactive trainer with a future session.
    -- A SHARED advisory lock on the trainer (key space 2201) conflicts with the
    -- EXCLUSIVE one trg_trainer_deactivation_guard takes, so one of the two
    -- waits for the other to commit and then sees its result. Sessions for the
    -- same trainer share the lock and never wait for each other. Advisory locks
    -- need no table privilege: the application stays read-only on trainer and
    -- staff (D-03). Held until the transaction ends.
    IF NOT coalesce(v_legacy, false) THEN
        PERFORM pg_advisory_xact_lock_shared(2201, (NEW.trainer_id % 2147483648)::int);
    END IF;
    IF NOT coalesce(v_legacy, false)
       AND NOT EXISTS (SELECT 1
                       FROM   akoma.trainer t
                       JOIN   akoma.staff   s ON s.staff_id = t.trainer_id
                       WHERE  t.trainer_id = NEW.trainer_id
                         AND  t.is_active AND s.is_active) THEN
        IF NOT EXISTS (SELECT 1 FROM akoma.trainer WHERE trainer_id = NEW.trainer_id) THEN
            RETURN NEW;   -- let fk_class_session_trainer report a missing trainer
        END IF;
        RAISE EXCEPTION 'Trainer % is not active and cannot lead a scheduled session', NEW.trainer_id
            USING ERRCODE = 'AK010',
                  HINT    = 'Choose an active trainer.';
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION akoma.trg_trainer_deactivation_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_id       bigint;
    v_sessions text;
BEGIN
    IF NOT (OLD.is_active AND NOT NEW.is_active) THEN
        RETURN NEW;
    END IF;
    v_id := (to_jsonb(NEW) ->> CASE TG_TABLE_NAME WHEN 'trainer' THEN 'trainer_id' ELSE 'staff_id' END)::bigint;
    -- OBS-22: EXCLUSIVE advisory lock on the trainer (see the shared lock in
    -- trg_class_session_trainer_available), so a session being created for
    -- them right now is committed, and visible below, before this check runs.
    PERFORM pg_advisory_xact_lock(2201, (v_id % 2147483648)::int);
    SELECT string_agg(session_id::text, ', ' ORDER BY starts_at)
    INTO   v_sessions
    FROM   akoma.class_session
    WHERE  trainer_id = v_id
      AND  status     = 'scheduled'
      AND  starts_at  > now();
    IF v_sessions IS NOT NULL THEN
        RAISE EXCEPTION 'Trainer % still leads future scheduled sessions (%) and cannot be deactivated', v_id, v_sessions
            USING ERRCODE = 'AK010',
                  HINT    = 'Reassign those sessions to another trainer or cancel them first.';
    END IF;
    RETURN NEW;
END;
$$;

COMMIT;
