-- =====================================================================
-- 007_consistency_fixes.sql  (one-off, for databases built before it)
-- Cross-project consistency audit fixes (2026-12-12):
--   C-02  once a class has started, its class type, trainer, times, capacity
--         and delivery are history and can no longer change (AK003); a
--         future session cannot be moved into the past. Cancelling is still
--         allowed. Legacy import exempt.
--   C-05  the database stamps class_session.cancelled_at (as it already does
--         for bookings); only the legacy import keeps a supplied time.
--   C-06  table comment on class_session matches D-01 (mistaken sessions
--         may be deleted).
-- A fresh build does NOT need this: db/schema/09 and 16 already contain the
-- same code (the function below is copied from 16_history_rules.sql unchanged).
-- Needs 006_pre_submission_fixes.sql to have been applied first.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/007_consistency_fixes.sql
-- One transaction: if anything fails, nothing is changed. Refuses to run twice.
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'akoma' AND p.proname = 'trg_class_session_delete_rules') THEN
        RAISE EXCEPTION 'Apply db/dev_changes/006_pre_submission_fixes.sql to database % first', current_database();
    END IF;
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
               WHERE n.nspname = 'akoma' AND p.proname = 'trg_class_session_rules'
                 AND p.prosrc LIKE '%rescheduled into the future%') THEN
        RAISE EXCEPTION '007_consistency_fixes.sql has already been applied to database %', current_database();
    END IF;
END
$guard$;

-- ---------------- C-02 and C-05 (as in 16_history_rules.sql) ----------------
-- The trigger trg_class_session_rules already exists and keeps pointing at
-- this function; only the function body changes.
CREATE OR REPLACE FUNCTION akoma.trg_class_session_rules()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_legacy boolean := coalesce(akoma.is_legacy_import_staff(akoma.current_actor_staff_id()), false);
BEGIN
    IF OLD.status = 'cancelled' THEN
        RAISE EXCEPTION 'Session % is cancelled and cannot be changed; schedule a new session instead', OLD.session_id
            USING ERRCODE = 'AK003';
    END IF;
    IF NEW.created_by_staff_id IS DISTINCT FROM OLD.created_by_staff_id
    OR NEW.created_at          IS DISTINCT FROM OLD.created_at THEN
        RAISE EXCEPTION 'Session %: who created it, and when, cannot change', OLD.session_id
            USING ERRCODE = 'AK003';
    END IF;
    IF NOT v_legacy
       AND (NEW.class_type_id, NEW.trainer_id, NEW.starts_at, NEW.ends_at, NEW.capacity, NEW.delivery_mode, NEW.join_details)
           IS DISTINCT FROM
           (OLD.class_type_id, OLD.trainer_id, OLD.starts_at, OLD.ends_at, OLD.capacity, OLD.delivery_mode, OLD.join_details) THEN
        IF OLD.starts_at <= now() THEN
            RAISE EXCEPTION 'Session % started at % and is history: its class, trainer, times, capacity and delivery cannot change', OLD.session_id, OLD.starts_at
                USING ERRCODE = 'AK003',
                      HINT    = 'Only cancelling is still possible for a class that has started.';
        END IF;
        IF NEW.starts_at IS DISTINCT FROM OLD.starts_at AND NEW.starts_at <= now() THEN
            RAISE EXCEPTION 'Session % cannot be moved to %: a session can only be rescheduled into the future', OLD.session_id, NEW.starts_at
                USING ERRCODE = 'AK003';
        END IF;
    END IF;
    IF OLD.status = 'scheduled' AND NEW.status = 'cancelled'
       AND NOT (NEW.cancelled_by_staff_id IS NOT NULL
                AND akoma.is_legacy_import_staff(NEW.cancelled_by_staff_id)) THEN
        NEW.cancelled_at := now();
    END IF;
    RETURN NEW;
END;
$$;

-- ---------------- C-06 (as in 09_class_session.sql) ----------------
COMMENT ON TABLE  akoma.class_session IS 'Scheduled class occurrences (in person or virtual). History is cancelled, never deleted; only a never-booked future session created by mistake may be deleted (D-01).';

COMMIT;
