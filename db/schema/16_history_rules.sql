-- =====================================================================
-- 16_history_rules.sql   (Activity 5 - history is never lost)
--
--   membership_period  PLN-04  end_date set once (correction: owner/manager only, AMB-33)
--                      AMB-35  no new period before the member's latest start
--                              (legacy import exempt)
--                      only end_date may ever change; never deleted
--   plan_price         PLN-07/12  never edited, never deleted, no back-dating
--                              (legacy import exempt); recorded_at set by the DB
--   booking            never deleted (cancel instead)
--   member             never deleted once it is history (anonymise instead).
--                      The ONE exception, like D-01 for sessions: a member
--                      created by mistake - no booking, plan period or note,
--                      never the actor of a change - may be deleted (AMB-47);
--                      the delete is audited
--   class_session      never deleted once it is history (cancel instead). The
--                      ONE exception: a session created by mistake - still
--                      scheduled, not started, never booked - may be deleted
--                      (D-01); the delete is audited with the old row
--   class_session      a cancelled session is final; once a class has started,
--                      its type, trainer, times, capacity and delivery are
--                      history and cannot change (C-02); cancelled_at is
--                      stamped by the database (C-05); legacy import exempt
--   member             an anonymised member is final
--   member_note        append-only (corrections are new notes); deletion stays
--                      possible for retention, controlled by privileges (script 18)
--   trainer / staff    (Phase 9, DEF-01) a scheduled session is led by an
--                      active trainer; a trainer with future scheduled
--                      sessions cannot be deactivated (owner decision)
--   room               (AMB-01) the same two rules for rooms: a scheduled
--                      session is never given an inactive room; a room with
--                      future scheduled sessions cannot be deactivated
-- SQLSTATE: AK006 history change refused, AK007 price change refused,
--           AK009 delete refused, AK003 cancelled session change refused,
--           AK010 trainer not available.
-- =====================================================================
BEGIN;

-- ---------------- generic: refuse DELETE ----------------
CREATE FUNCTION akoma.trg_refuse_delete()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION '% rows are history and are never deleted: %', TG_TABLE_NAME, TG_ARGV[0]
        USING ERRCODE = 'AK009';
END;
$$;

CREATE TRIGGER trg_booking_no_delete           BEFORE DELETE ON akoma.booking
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_refuse_delete('cancel the booking instead');
CREATE TRIGGER trg_membership_period_no_delete BEFORE DELETE ON akoma.membership_period
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_refuse_delete('close the period instead');
CREATE TRIGGER trg_plan_price_no_delete        BEFORE DELETE ON akoma.plan_price
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_refuse_delete('add a new price row instead');

-- ---------------- membership_period ----------------
CREATE FUNCTION akoma.trg_membership_period_rules()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_latest     date;
    v_actor_role text;
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.recorded_at := now();   -- when it was recorded is the database's fact
        IF NOT akoma.is_legacy_import_staff(NEW.recorded_by_staff_id) THEN
            SELECT max(start_date) INTO v_latest
            FROM   akoma.membership_period WHERE member_id = NEW.member_id;
            IF v_latest IS NOT NULL AND NEW.start_date < v_latest THEN
                RAISE EXCEPTION 'A period for member % cannot start on %: history already exists from %. Plan changes can only be back-dated to the start of the current period (AMB-35).',
                    NEW.member_id, NEW.start_date, v_latest
                    USING ERRCODE = 'AK006';
            END IF;
        END IF;
        RETURN NEW;
    END IF;

    -- UPDATE: only end_date may change.
    IF NEW.member_id            IS DISTINCT FROM OLD.member_id
    OR NEW.plan_id              IS DISTINCT FROM OLD.plan_id
    OR NEW.start_date           IS DISTINCT FROM OLD.start_date
    OR NEW.recorded_by_staff_id IS DISTINCT FROM OLD.recorded_by_staff_id
    OR NEW.recorded_at          IS DISTINCT FROM OLD.recorded_at THEN
        RAISE EXCEPTION 'Membership period %: only end_date may change; record a new period instead', OLD.period_id
            USING ERRCODE = 'AK006';
    END IF;

    -- PLN-04: end_date is set once (from empty). Correcting a set end date is
    -- an owner/manager action (AMB-33); the audit log records who did it.
    IF OLD.end_date IS NOT NULL AND NEW.end_date IS DISTINCT FROM OLD.end_date THEN
        SELECT role INTO v_actor_role FROM akoma.staff WHERE staff_id = akoma.current_actor_staff_id();
        IF v_actor_role IS NULL OR v_actor_role NOT IN ('owner', 'manager') THEN
            RAISE EXCEPTION 'Membership period % already ended on %; only an owner or manager may correct it',
                OLD.period_id, OLD.end_date
                USING ERRCODE = 'AK006';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_membership_period_rules
    BEFORE INSERT OR UPDATE ON akoma.membership_period
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_membership_period_rules();

-- ---------------- plan_price ----------------
CREATE FUNCTION akoma.trg_plan_price_rules()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        RAISE EXCEPTION 'Plan price % is history and cannot be edited; add a new price with a new effective_from', OLD.plan_price_id
            USING ERRCODE = 'AK007';
    END IF;

    NEW.recorded_at := now();
    -- PLN-12 / AMB-38: a back-dated price would silently change "the price on a past date".
    IF NEW.effective_from < current_date AND NOT akoma.is_legacy_import_staff(NEW.recorded_by_staff_id) THEN
        RAISE EXCEPTION 'A price cannot take effect in the past (% is before today, %)', NEW.effective_from, current_date
            USING ERRCODE = 'AK007';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_plan_price_rules
    BEFORE INSERT OR UPDATE ON akoma.plan_price
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_plan_price_rules();

-- ---------------- class_session: delete only a session created by mistake ----------------
-- A session becomes history the moment it is booked, starts, or is
-- cancelled: from then on it is cancelled, never deleted. Before that it is
-- only a schedule entry, and removing a mistaken entry loses nothing the
-- business needs (BQ1 counts sessions that HAPPENED in a month). The
-- DELETE itself is still audited (17_audit.sql: action 'delete', old row,
-- acting staff member), so "who removed it and when" stays answerable.
-- Concurrency: DELETE locks the session row, the same row a new booking
-- locks (13_booking_rules.sql), so a booking and a delete cannot pass each
-- other; fk_booking_session (RESTRICT) remains the last line of defence.
CREATE FUNCTION akoma.trg_class_session_delete_rules()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status <> 'scheduled' THEN
        RAISE EXCEPTION 'class_session rows are history and are never deleted: session % is cancelled', OLD.session_id
            USING ERRCODE = 'AK009';
    END IF;
    IF OLD.starts_at <= now() THEN
        RAISE EXCEPTION 'class_session rows are history and are never deleted: session % has already started; cancel it instead', OLD.session_id
            USING ERRCODE = 'AK009';
    END IF;
    IF EXISTS (SELECT 1 FROM akoma.booking WHERE session_id = OLD.session_id) THEN
        RAISE EXCEPTION 'class_session rows are history and are never deleted: session % has bookings (active or cancelled); cancel it instead', OLD.session_id
            USING ERRCODE = 'AK009';
    END IF;
    RETURN OLD;
END;
$$;

CREATE TRIGGER trg_class_session_delete_rules
    BEFORE DELETE ON akoma.class_session
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_class_session_delete_rules();

COMMENT ON FUNCTION akoma.trg_class_session_delete_rules() IS
    'D-01: only a scheduled, not yet started, never booked session may be deleted (AK009 otherwise). Audited.';

-- ---------------- class_session: cancelled is final; a started class is history ----------------
-- C-02 (consistency audit): once a class has started, what it WAS - its
-- class type, trainer, times, capacity and delivery - is history that BQ1
-- and BQ2 report on (MODEL.md sec. 6.2: "past sessions must keep their type
-- and trainer"). Those columns can then no longer change, and a future
-- session cannot be moved into the past. Cancelling a started class is still
-- allowed (status only). Legacy import (administrator as the system
-- identity) exempt, as everywhere else.
-- C-05: like booking.cancelled_at, the DATABASE records when a session was
-- cancelled; only the legacy import keeps the historical time it supplies.
CREATE FUNCTION akoma.trg_class_session_rules()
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
       AND (NEW.class_type_id, NEW.trainer_id, NEW.starts_at, NEW.ends_at, NEW.capacity, NEW.delivery_mode, NEW.join_details, NEW.room_id)
           IS DISTINCT FROM
           (OLD.class_type_id, OLD.trainer_id, OLD.starts_at, OLD.ends_at, OLD.capacity, OLD.delivery_mode, OLD.join_details, OLD.room_id) THEN
        IF OLD.starts_at <= now() THEN
            RAISE EXCEPTION 'Session % started at % and is history: its class, trainer, times, capacity, delivery and room cannot change', OLD.session_id, OLD.starts_at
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

CREATE TRIGGER trg_class_session_rules
    BEFORE UPDATE ON akoma.class_session
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_class_session_rules();

-- ---------------- member: delete only a member created by mistake (AMB-47) ----------------
-- A member becomes history the moment anything refers to them: a booking
-- (held, made or cancelled by them), a plan period, a note, or an audit row
-- naming them as the actor. From then on they are anonymised, never
-- deleted. Before that the row is only a mistaken entry, and removing it
-- loses nothing the business needs. The DELETE itself is audited
-- (17_audit.sql: action 'delete', acting staff member).
-- SECURITY DEFINER: the check must see member notes, which the application
-- role cannot read (akoma_private); it reveals only "has notes", never content.
-- The RESTRICT foreign keys stay behind this as the last line of defence.
CREATE FUNCTION akoma.trg_member_delete_rules()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, akoma, akoma_private
AS $$
DECLARE
    v_reason text;
BEGIN
    v_reason := CASE
        WHEN OLD.status = 'anonymised'
            THEN 'is anonymised'
        WHEN EXISTS (SELECT 1 FROM akoma.booking
                     WHERE OLD.member_id IN (member_id, booked_by_member_id, cancelled_by_member_id))
            THEN 'has bookings'
        WHEN EXISTS (SELECT 1 FROM akoma.membership_period WHERE member_id = OLD.member_id)
            THEN 'has plan history'
        WHEN EXISTS (SELECT 1 FROM akoma_private.member_note WHERE member_id = OLD.member_id)
            THEN 'has notes'
        WHEN EXISTS (SELECT 1 FROM akoma.audit_log WHERE changed_by_member_id = OLD.member_id)
            THEN 'is the actor of recorded changes'
    END;
    IF v_reason IS NOT NULL THEN
        RAISE EXCEPTION 'member rows are history and are never deleted: member % %; anonymise the member instead', OLD.member_id, v_reason
            USING ERRCODE = 'AK009';
    END IF;
    RETURN OLD;
END;
$$;

CREATE TRIGGER trg_member_delete_rules
    BEFORE DELETE ON akoma.member
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_member_delete_rules();

COMMENT ON FUNCTION akoma.trg_member_delete_rules() IS
    'AMB-47: only a member with no history (no booking, period, note or recorded action) may be deleted (AK009 otherwise). Audited.';

-- ---------------- member: anonymised is final ----------------
CREATE FUNCTION akoma.trg_member_rules()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF OLD.status = 'anonymised' THEN
        RAISE EXCEPTION 'Member % is anonymised and cannot be changed', OLD.member_id
            USING ERRCODE = 'AK006';
    END IF;
    IF NEW.created_at IS DISTINCT FROM OLD.created_at THEN
        RAISE EXCEPTION 'Member %: created_at cannot change', OLD.member_id USING ERRCODE = 'AK006';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_member_rules
    BEFORE UPDATE ON akoma.member
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_member_rules();

-- ---------------- member: anonymising also erases the member's notes ----------------
-- AMB-26 (2026-12-12 review, issue 11): an erasure must not leave health notes
-- behind. When a member becomes anonymised, every note of that member is
-- deleted in the same statement, so both happen or neither does. One DELETE
-- removes whole correction chains (fk_member_note_supersedes_same_member is
-- NO ACTION, checked at the end of the statement). trg_audit_member_note
-- records each deletion with the acting staff member and no content.
-- SECURITY DEFINER: the application role cannot touch akoma_private. As a
-- trigger function it cannot be called directly, and it acts only on the row
-- being anonymised.
CREATE FUNCTION akoma.trg_member_anonymise_erases_notes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, akoma, akoma_private
AS $$
BEGIN
    DELETE FROM akoma_private.member_note WHERE member_id = NEW.member_id;
    RETURN NULL;   -- AFTER trigger: return value ignored
END;
$$;

CREATE TRIGGER trg_member_anonymise_erases_notes
    AFTER UPDATE OF status ON akoma.member
    FOR EACH ROW
    WHEN (OLD.status IS DISTINCT FROM 'anonymised' AND NEW.status = 'anonymised')
    EXECUTE FUNCTION akoma.trg_member_anonymise_erases_notes();

COMMENT ON FUNCTION akoma.trg_member_anonymise_erases_notes() IS
    'AMB-26: anonymising a member deletes all their notes in the same transaction; each deletion is audited without content.';

-- ---------------- member_note: append-only ----------------
CREATE FUNCTION akoma.trg_member_note_append_only()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'Member note % cannot be edited; write a new note that supersedes it', OLD.note_id
        USING ERRCODE = 'AK006';
END;
$$;

CREATE TRIGGER trg_member_note_append_only
    BEFORE UPDATE ON akoma_private.member_note
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_member_note_append_only();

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

CREATE TRIGGER trg_trainer_deactivation_guard
    BEFORE UPDATE OF is_active ON akoma.trainer
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_trainer_deactivation_guard();
CREATE TRIGGER trg_staff_deactivation_guard
    BEFORE UPDATE OF is_active ON akoma.staff
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_trainer_deactivation_guard();

COMMENT ON FUNCTION akoma.trg_class_session_trainer_available() IS 'DEF-01: a scheduled session is led by an active trainer (AK010); legacy import exempt.';
COMMENT ON FUNCTION akoma.trg_trainer_deactivation_guard() IS 'DEF-01: no deactivation of a trainer (or their staff row) while they lead future scheduled sessions (AK010).';

-- ---------------- room availability (AMB-01, 2026-12-12) ----------------
-- Same two rules as for trainers. (1) A session that is (or stays) scheduled
-- is never given an INACTIVE room. Checked when a session is created and
-- when its room changes. Legacy import exempt, as for trainers.
-- (0) Evaluation, 2026-12-12 (AMB-01 revised): a scheduled IN-PERSON session
-- must name a room (AK014) when it is created, switched to in person, or
-- loses its room. Migrated sessions keep no room (not touched by this rule
-- unless one of those changes is made); virtual sessions have none
-- (ck_class_session_room_only_in_person); legacy import exempt.
CREATE FUNCTION akoma.trg_class_session_room_available()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_legacy boolean;
BEGIN
    IF NEW.status <> 'scheduled' THEN
        RETURN NEW;
    END IF;
    v_legacy := akoma.is_legacy_import_staff(
                    CASE WHEN TG_OP = 'INSERT' THEN NEW.created_by_staff_id
                         ELSE akoma.current_actor_staff_id() END);
    IF NEW.room_id IS NULL THEN
        IF NEW.delivery_mode = 'in_person'
           AND (TG_OP = 'INSERT' OR OLD.delivery_mode <> 'in_person' OR OLD.room_id IS NOT NULL)
           AND NOT coalesce(v_legacy, false) THEN
            RAISE EXCEPTION 'An in-person session must name a room'
                USING ERRCODE = 'AK014',
                      HINT    = 'Choose an active room (akoma.room), or make the session virtual.';
        END IF;
        RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.room_id IS NOT DISTINCT FROM OLD.room_id THEN
        RETURN NEW;
    END IF;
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

CREATE TRIGGER trg_class_session_room_available
    BEFORE INSERT OR UPDATE OF room_id, delivery_mode ON akoma.class_session
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_class_session_room_available();

-- (2) A room that still has FUTURE scheduled sessions cannot be deactivated
--     until they are moved to another room or cancelled.
CREATE FUNCTION akoma.trg_room_deactivation_guard()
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

CREATE TRIGGER trg_room_deactivation_guard
    BEFORE UPDATE OF is_active ON akoma.room
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_room_deactivation_guard();

COMMENT ON FUNCTION akoma.trg_class_session_room_available() IS 'AMB-01: a new scheduled in-person session names a room (AK014); a scheduled session is never given an inactive room (AK010); legacy import exempt.';
COMMENT ON FUNCTION akoma.trg_room_deactivation_guard() IS 'AMB-01: no deactivation of a room while it has future scheduled sessions (AK010).';

COMMIT;
