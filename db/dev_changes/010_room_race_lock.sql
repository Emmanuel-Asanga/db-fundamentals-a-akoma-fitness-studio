-- =====================================================================
-- 010_room_race_lock.sql  (one-off, for databases built before it)
-- OBS-22 for rooms (2026-12-12): deactivating a room and scheduling a
-- session in it at the same moment could both succeed, leaving an inactive
-- room with a future scheduled session.
-- db/tests/system/14_room_deactivation_race.sh shows it in both orders.
-- The fix, the same as 009 for trainers: the session rule takes a SHARED
-- advisory lock on the room (key space 2202) and the room deactivation
-- guard an EXCLUSIVE one, so one of the two operations waits for the other
-- and is then refused with AK010.
-- A fresh build does NOT need this: db/schema/16_history_rules.sql already
-- contains the same two functions. They are copied from there unchanged
-- (checked by db/tests/system/08_fingerprint.sql). No table, row, trigger
-- or privilege changes.
-- Needs 009_trainer_race_lock.sql to have been applied first.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/010_room_race_lock.sql
-- One transaction: if anything fails, nothing is changed. Refuses to run twice.
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'akoma' AND p.proname = 'trg_class_session_trainer_available'
                     AND p.prosrc LIKE '%pg_advisory_xact_lock_shared(2201%') THEN
        RAISE EXCEPTION 'Apply db/dev_changes/009_trainer_race_lock.sql to database % first', current_database();
    END IF;
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
               WHERE n.nspname = 'akoma' AND p.proname = 'trg_class_session_room_available'
                 AND p.prosrc LIKE '%pg_advisory_xact_lock_shared(2202%') THEN
        RAISE EXCEPTION '010_room_race_lock.sql has already been applied to database %', current_database();
    END IF;
END
$guard$;

-- ---------------- as in 16_history_rules.sql ----------------
CREATE OR REPLACE FUNCTION akoma.trg_class_session_room_available()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_legacy boolean;
BEGIN
    IF NEW.status <> 'scheduled' OR NEW.room_id IS NULL THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.room_id IS NOT DISTINCT FROM OLD.room_id THEN
        RETURN NEW;
    END IF;
    v_legacy := akoma.is_legacy_import_staff(
                    CASE WHEN TG_OP = 'INSERT' THEN NEW.created_by_staff_id
                         ELSE akoma.current_actor_staff_id() END);
    -- OBS-22 for rooms (2026-12-12): the same race as for trainers. A SHARED
    -- advisory lock on the room (key space 2202) conflicts with the EXCLUSIVE
    -- one trg_room_deactivation_guard takes, so a session for a room and that
    -- room's deactivation cannot both commit; the second waits, then gets AK010.
    -- Sessions in the same room share the lock and never wait for each other.
    IF NOT coalesce(v_legacy, false) THEN
        PERFORM pg_advisory_xact_lock_shared(2202, (NEW.room_id % 2147483648)::int);
    END IF;
    IF NOT coalesce(v_legacy, false)
       AND EXISTS (SELECT 1 FROM akoma.room WHERE room_id = NEW.room_id AND NOT is_active) THEN
        RAISE EXCEPTION 'Room % is not active and cannot be used for a scheduled session', NEW.room_id
            USING ERRCODE = 'AK010',
                  HINT    = 'Choose an active room.';
    END IF;
    RETURN NEW;   -- a missing room is reported by fk_class_session_room
END;
$$;

CREATE OR REPLACE FUNCTION akoma.trg_room_deactivation_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_sessions text;
BEGIN
    IF NOT (OLD.is_active AND NOT NEW.is_active) THEN
        RETURN NEW;
    END IF;
    -- OBS-22 for rooms: EXCLUSIVE advisory lock on the room (see the shared lock
    -- in trg_class_session_room_available), so a session being created in it
    -- right now is committed, and visible below, before this check runs.
    PERFORM pg_advisory_xact_lock(2202, (NEW.room_id % 2147483648)::int);
    SELECT string_agg(session_id::text, ', ' ORDER BY starts_at)
    INTO   v_sessions
    FROM   akoma.class_session
    WHERE  room_id   = NEW.room_id
      AND  status    = 'scheduled'
      AND  starts_at > now();
    IF v_sessions IS NOT NULL THEN
        RAISE EXCEPTION 'Room % still has future scheduled sessions (%) and cannot be deactivated', NEW.room_id, v_sessions
            USING ERRCODE = 'AK010',
                  HINT    = 'Move those sessions to another room or cancel them first.';
    END IF;
    RETURN NEW;
END;
$$;

COMMIT;
