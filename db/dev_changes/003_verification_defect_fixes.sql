-- =====================================================================
-- 003_verification_defect_fixes.sql  (one-off, for databases built BEFORE Phase 9)
-- Phase 9 Activity 9: brings an existing akoma database up to the corrected
-- db/schema scripts. A fresh build does NOT need this: 13_booking_rules.sql,
-- 16_history_rules.sql and 17_audit.sql already hold the same code. This
-- file is GENERATED from those three scripts (identical function bodies), so
-- the Activity 8 schema fingerprint of a migrated database equals a fresh build.
--
--   DEF-01  scheduled sessions need an active trainer; no deactivation of a
--           trainer with future scheduled sessions        (AK010, 2 functions, 3 triggers)
--   DEF-02  no row may name the system identity (except administrators) or
--           an inactive staff member as its actor          (AK008, 1 function, 5 triggers)
--   DEF-05 / OBS-16  the database stamps booking.cancelled_at; only the legacy
--           import may insert an already-cancelled booking (AK003, trg_booking_rules replaced)
--
-- No data is changed. The new rules apply to changes made from now on;
-- existing rows (and audit rows) stay as they are.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/003_verification_defect_fixes.sql
-- One transaction: if anything fails, nothing is changed. Refuses to run twice.
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
               WHERE n.nspname = 'akoma' AND p.proname = 'trg_actor_accountable') THEN
        RAISE EXCEPTION '003_verification_defect_fixes.sql has already been applied to database %', current_database();
    END IF;
END
$guard$;

-- ---------------- DEF-05 / OBS-16: booking rules (body from 13_booking_rules.sql) ----------------
CREATE OR REPLACE FUNCTION akoma.trg_booking_rules()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_session  akoma.class_session%ROWTYPE;
    v_active   integer;
    v_legacy   boolean;
BEGIN
    -- ============================ UPDATE ============================
    IF TG_OP = 'UPDATE' THEN
        -- BKG-06: the booking's identity and origin never change.
        IF NEW.member_id         IS DISTINCT FROM OLD.member_id
        OR NEW.session_id        IS DISTINCT FROM OLD.session_id
        OR NEW.booked_at         IS DISTINCT FROM OLD.booked_at
        OR NEW.booked_by_staff_id  IS DISTINCT FROM OLD.booked_by_staff_id
        OR NEW.booked_by_member_id IS DISTINCT FROM OLD.booked_by_member_id
        OR NEW.legacy_booking_id IS DISTINCT FROM OLD.legacy_booking_id THEN
            RAISE EXCEPTION 'Booking % cannot be moved or re-attributed; cancel it and create a new booking', OLD.booking_id
                USING ERRCODE = 'AK003';
        END IF;

        -- CAP-07: a cancelled booking is final (no revival, no edits).
        IF OLD.status = 'cancelled' THEN
            RAISE EXCEPTION 'Booking % is cancelled and cannot be changed; make a new booking instead', OLD.booking_id
                USING ERRCODE = 'AK003';
        END IF;

        -- AMB-22: cancelling is allowed only before the session starts.
        IF OLD.status = 'booked' AND NEW.status = 'cancelled' THEN
            -- Phase 9 (OBS-16, owner decision 2026-12-11): like booked_at, the
            -- database - not the client - records WHEN a booking was cancelled,
            -- so a cancellation cannot be back- or forward-dated in a dispute.
            -- Only the legacy import (administrator acting as the system
            -- identity) keeps the historical time it supplies.
            IF NOT (NEW.cancelled_by_staff_id IS NOT NULL
                    AND akoma.is_legacy_import_staff(NEW.cancelled_by_staff_id)) THEN
                NEW.cancelled_at := now();
            END IF;
            SELECT * INTO v_session FROM akoma.class_session WHERE session_id = OLD.session_id;
            IF NEW.cancelled_at >= v_session.starts_at THEN
                RAISE EXCEPTION 'Booking % cannot be cancelled: session % started at %', OLD.booking_id, v_session.session_id, v_session.starts_at
                    USING ERRCODE = 'AK002';
            END IF;
        END IF;

        RETURN NEW;
    END IF;

    -- ============================ INSERT ============================
    v_legacy := NEW.booked_by_staff_id IS NOT NULL
                AND akoma.is_legacy_import_staff(NEW.booked_by_staff_id);

    -- A row inserted as already cancelled takes no place. Only the legacy
    -- import may insert one (historical rows); for everyone else a booking
    -- starts as 'booked' and is cancelled later, so both of its times are
    -- the database's (Phase 9, OBS-16).
    -- (Only 'cancelled' is checked here: any other non-'booked' value is left
    -- for ck_booking_status to reject with its own name.)
    IF NEW.status <> 'booked' THEN
        IF NEW.status = 'cancelled' AND NOT v_legacy THEN
            RAISE EXCEPTION 'A new booking must start as booked; cancel it afterwards so the database records when'
                USING ERRCODE = 'AK003';
        END IF;
        RETURN NEW;
    END IF;

    PERFORM akoma.assert_safe_isolation();

    -- Step 1: LOCK the session row. Concurrent bookings for this session
    -- queue here, one at a time, until the holder commits or rolls back.
    SELECT * INTO v_session
    FROM   akoma.class_session
    WHERE  session_id = NEW.session_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN NEW;   -- let fk_booking_session report the missing session
    END IF;

    -- AMB-36: only scheduled sessions ...
    IF v_session.status <> 'scheduled' THEN
        RAISE EXCEPTION 'Session % is cancelled and cannot be booked', v_session.session_id
            USING ERRCODE = 'AK002';
    END IF;

    IF NOT v_legacy THEN
        -- ... that have not started (legacy import exempt: decision Q3).
        IF v_session.starts_at <= now() THEN
            RAISE EXCEPTION 'Session % started at % and can no longer be booked', v_session.session_id, v_session.starts_at
                USING ERRCODE = 'AK002';
        END IF;
        -- The database, not the client, records when a booking was made,
        -- so a booking time cannot be back-dated in a dispute.
        NEW.booked_at := now();
    END IF;

    -- Step 2: COUNT active bookings. Under READ COMMITTED this statement
    -- takes a fresh snapshot, so it sees bookings committed while we waited.
    SELECT count(*) INTO v_active
    FROM   akoma.booking
    WHERE  session_id = NEW.session_id
      AND  status = 'booked';

    -- Step 3: REFUSE if full. Applies to the legacy import too (booking 94).
    IF v_active >= v_session.capacity THEN
        RAISE EXCEPTION 'Session % is full (% of % places taken)', v_session.session_id, v_active, v_session.capacity
            USING ERRCODE = 'AK001',
                  HINT  = 'Choose another session or wait for a cancellation.';
    END IF;

    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION akoma.trg_booking_rules() IS 'Capacity (lock session + count), booking window, cancellation window, one-way status, immutable booking identity; booked_at and cancelled_at stamped by the database (legacy import exempt).';

-- ---------------- trainer availability (Phase 9, DEF-01) ----------------
-- fk_class_session_trainer proves only that the trainer EXISTS. A trigger is
-- needed because the rule reads other tables (trainer.is_active and
-- staff.is_active), which a CHECK constraint cannot do.
-- (1) A session that is (or stays) scheduled may only be given an ACTIVE
--     trainer who is also an active member of staff. Checked when a session
--     is created and when its trainer changes. Legacy import exempt
--     (historical sessions of people who have since left).
CREATE FUNCTION akoma.trg_class_session_trainer_available()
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

CREATE TRIGGER trg_class_session_trainer_available
    BEFORE INSERT OR UPDATE OF trainer_id ON akoma.class_session
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_class_session_trainer_available();

-- (2) Owner decision: a trainer who still leads FUTURE scheduled sessions
--     cannot be deactivated - neither as a trainer nor as a member of staff -
--     until those sessions are reassigned or cancelled. Nothing is left
--     without a trainer, and BQ2 never credits a departed trainer.
CREATE FUNCTION akoma.trg_trainer_deactivation_guard()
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

CREATE TRIGGER trg_trainer_deactivation_guard
    BEFORE UPDATE OF is_active ON akoma.trainer
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_trainer_deactivation_guard();
CREATE TRIGGER trg_staff_deactivation_guard
    BEFORE UPDATE OF is_active ON akoma.staff
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_trainer_deactivation_guard();

COMMENT ON FUNCTION akoma.trg_class_session_trainer_available() IS 'DEF-01: a scheduled session is led by an active trainer (AK010); legacy import exempt.';
COMMENT ON FUNCTION akoma.trg_trainer_deactivation_guard() IS 'DEF-01: no deactivation of a trainer (or their staff row) while they lead future scheduled sessions (AK010).';

-- ---------------------------------------------------------------------
-- Phase 9 fix DEF-02 (owner decision 2026-12-11, option "refuse system +
-- inactive"): the staff member a row names as its actor must be someone who
-- can be held to account.
--   * the system "Legacy import" identity: administrators only (migration);
--     the application can no longer attribute a booking, a cancellation, a
--     price, a plan period, a session or a note to it
--   * an inactive (former) staff member: never - consistent with
--     set_actor_staff(), which already refuses them
-- Why a separate trigger and not inside trg_audit: trg_audit is SECURITY
-- DEFINER, so inside it current_user is always its owner and it cannot tell
-- the application from an administrator. This function runs with the
-- caller's rights (SECURITY INVOKER), BEFORE the row is written.
-- The actor columns checked are the same ones trg_audit trusts (step 1).
-- ---------------------------------------------------------------------
CREATE FUNCTION akoma.trg_actor_accountable()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_new    jsonb := to_jsonb(NEW);
    v_col    text;
    v_staff  bigint;
    v_role   text;
    v_active boolean;
BEGIN
    v_col := CASE
        WHEN TG_TABLE_NAME = 'booking' AND TG_OP = 'INSERT' THEN 'booked_by_staff_id'
        WHEN TG_TABLE_NAME IN ('booking', 'class_session') AND TG_OP = 'UPDATE'
             AND (to_jsonb(OLD) ->> 'status') IS DISTINCT FROM (v_new ->> 'status') THEN 'cancelled_by_staff_id'
        WHEN TG_TABLE_NAME = 'class_session' AND TG_OP = 'INSERT' THEN 'created_by_staff_id'
        WHEN TG_TABLE_NAME IN ('plan_price', 'membership_period') AND TG_OP = 'INSERT' THEN 'recorded_by_staff_id'
        WHEN TG_TABLE_NAME = 'member_note' AND TG_OP = 'INSERT' THEN 'written_by_staff_id'
    END;
    v_staff := (v_new ->> v_col)::bigint;
    IF v_staff IS NULL THEN
        RETURN NEW;            -- no staff named on the row: the transaction actor applies
    END IF;

    SELECT role, is_active INTO v_role, v_active FROM akoma.staff WHERE staff_id = v_staff;
    IF NOT FOUND THEN
        RETURN NEW;            -- let the foreign key report a missing staff member
    END IF;
    IF v_role = 'system' AND NOT pg_has_role(current_user, 'akoma_admin', 'MEMBER') THEN
        RAISE EXCEPTION 'Only an administrator may record % as the system (Legacy import) identity', v_col
            USING ERRCODE = 'AK008',
                  HINT    = 'Name the staff member who is actually making the change.';
    END IF;
    IF NOT v_active THEN
        RAISE EXCEPTION '% names staff member %, who is no longer active', v_col, v_staff
            USING ERRCODE = 'AK008',
                  HINT    = 'Name the staff member who is actually making the change.';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_actor_accountable BEFORE INSERT OR UPDATE ON akoma.booking
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_actor_accountable();
CREATE TRIGGER trg_actor_accountable BEFORE INSERT OR UPDATE ON akoma.class_session
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_actor_accountable();
CREATE TRIGGER trg_actor_accountable BEFORE INSERT ON akoma.plan_price
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_actor_accountable();
CREATE TRIGGER trg_actor_accountable BEFORE INSERT ON akoma.membership_period
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_actor_accountable();
CREATE TRIGGER trg_actor_accountable BEFORE INSERT ON akoma_private.member_note
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_actor_accountable();
COMMENT ON FUNCTION akoma.trg_actor_accountable() IS 'DEF-02: a row may not name the system identity (non-admins) or an inactive staff member as its actor (AK008).';

COMMIT;
