-- =====================================================================
-- 008_review_fixes.sql  (one-off, for databases built before it)
-- Fixes from the grading review (2026-12-12, MODEL.md section 17):
--   AMB-01  rooms: new table akoma.room, optional class_session.room_id
--           (in person only); a room is never booked twice (EXCLUDE);
--           an inactive room cannot be given to a class (AK010).
--   PLN-09 / AMB-15  a member needs a plan on the booking day (AK012).
--   AMB-46  a member cannot hold two overlapping classes (AK013), also when
--           a class is moved.
--   AMB-47  a member created by mistake (no history) may be deleted.
-- A fresh build does NOT need this: db/schema already contains the same
-- code. Every function below is copied from db/schema unchanged
-- (generated, then checked by db/tests/system/08_fingerprint.sql).
-- Existing rows are not touched: the new rules apply to new bookings and
-- changes only; existing sessions keep no room (NULL).
-- Needs 007_consistency_fixes.sql to have been applied first.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/008_review_fixes.sql
-- One transaction: if anything fails, nothing is changed. Refuses to run twice.
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'akoma' AND p.proname = 'trg_class_session_rules'
                     AND p.prosrc LIKE '%rescheduled into the future%') THEN
        RAISE EXCEPTION 'Apply db/dev_changes/007_consistency_fixes.sql to database % first', current_database();
    END IF;
    IF to_regclass('akoma.room') IS NOT NULL THEN
        RAISE EXCEPTION '008_review_fixes.sql has already been applied to database %', current_database();
    END IF;
END
$guard$;

-- ---------------- AMB-01 rooms (as in 08a_room.sql) ----------------
CREATE TABLE akoma.room (
    room_id    bigint  GENERATED ALWAYS AS IDENTITY,
    name       text    NOT NULL,
    is_active  boolean NOT NULL DEFAULT true,

    CONSTRAINT pk_room PRIMARY KEY (room_id),
    CONSTRAINT ck_room_name_not_blank CHECK (btrim(name) <> ''),
    CONSTRAINT ck_room_name_length    CHECK (char_length(name) <= 100)
);

-- "Studio A" and "studio a " are the same room.
CREATE UNIQUE INDEX uq_room_name_ci ON akoma.room (lower(btrim(name)));

COMMENT ON TABLE  akoma.room IS 'Rooms where in-person classes are held. Deactivated, never deleted once used (AMB-01).';
COMMENT ON COLUMN akoma.room.is_active IS 'False when the room is no longer used. A scheduled session cannot be given an inactive room (AK010).';

ALTER TABLE akoma.class_session
    ADD COLUMN room_id bigint,
    ADD CONSTRAINT ex_class_session_room_no_overlap
        EXCLUDE USING gist (
            room_id WITH =,
            tstzrange(starts_at, ends_at, '[)') WITH &&
        ) WHERE (status = 'scheduled'),
    ADD CONSTRAINT ck_class_session_room_only_in_person
        CHECK (room_id IS NULL OR delivery_mode = 'in_person'),
    ADD CONSTRAINT fk_class_session_room FOREIGN KEY (room_id)
        REFERENCES akoma.room (room_id) ON DELETE RESTRICT ON UPDATE RESTRICT;

COMMENT ON COLUMN akoma.class_session.room_id IS 'Room of an in-person session; NULL = not recorded (all migrated sessions) or virtual. A room is never booked twice.';

-- audit log accepts the new entity (as in 11_audit_log.sql)
ALTER TABLE akoma.audit_log
    DROP CONSTRAINT ck_audit_log_entity_name,
    ADD CONSTRAINT ck_audit_log_entity_name CHECK (entity_name IN (
        'staff', 'trainer', 'member', 'membership_plan', 'plan_price',
        'membership_period', 'class_type', 'class_session', 'booking', 'member_note',
        'attendance', 'session_register',     -- attendance improvement (20_attendance.sql)
        'room'));

-- room rules (as in 16_history_rules.sql)
CREATE FUNCTION akoma.trg_class_session_room_available()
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
    BEFORE INSERT OR UPDATE OF room_id ON akoma.class_session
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

COMMENT ON FUNCTION akoma.trg_class_session_room_available() IS 'AMB-01: a scheduled session is never given an inactive room (AK010); legacy import exempt.';
COMMENT ON FUNCTION akoma.trg_room_deactivation_guard() IS 'AMB-01: no deactivation of a room while it has future scheduled sessions (AK010).';

-- the frozen fields of a started class now include the room (as in 16)
-- The trigger trg_class_session_rules already exists; only the body changes.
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

CREATE TRIGGER trg_audit_room              AFTER INSERT OR UPDATE OR DELETE ON akoma.room
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('room_id');

-- ---------------- PLN-09 / AMB-46 booking rules (as in 13_booking_rules.sql) ----------------
-- The trigger trg_booking_rules already exists; only the body changes.
CREATE OR REPLACE FUNCTION akoma.trg_booking_rules()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_session  akoma.class_session%ROWTYPE;
    v_active   integer;
    v_legacy   boolean;
    v_clash    bigint;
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

        -- Lock the MEMBER row as well (2026-12-12). Two bookings by the same
        -- member for DIFFERENT sessions lock different session rows, so without
        -- this they could both pass the overlap check below at the same moment.
        -- FOR NO KEY UPDATE does not block foreign-key checks (KEY SHARE).
        PERFORM 1 FROM akoma.member WHERE member_id = NEW.member_id FOR NO KEY UPDATE;
        IF NOT FOUND THEN
            RETURN NEW;   -- let fk_booking_member report the missing member
        END IF;

        -- PLN-09 / AMB-15: a plan on the day the booking is made, in studio
        -- time - the same date BQ4 uses for "the plan he was on when he made
        -- it". PAY_AS_YOU_GO covers drop-ins. Legacy import exempt.
        IF NOT EXISTS (SELECT 1
                       FROM   akoma.membership_period mp
                       WHERE  mp.member_id = NEW.member_id
                         AND  daterange(mp.start_date, mp.end_date, '[)')
                              @> (NEW.booked_at AT TIME ZONE 'Africa/Accra')::date) THEN
            RAISE EXCEPTION 'Member % has no membership plan on % and cannot book', NEW.member_id, (NEW.booked_at AT TIME ZONE 'Africa/Accra')::date
                USING ERRCODE = 'AK012',
                      HINT    = 'Record the member''s plan first (PAY_AS_YOU_GO covers drop-ins).';
        END IF;

        -- AMB-46: no second active booking for a class that overlaps this one
        -- (in person or virtual; classes the studio cancelled do not count).
        -- Booking the SAME session twice is left to the unique index.
        SELECT ob.session_id INTO v_clash
        FROM   akoma.booking       ob
        JOIN   akoma.class_session os ON os.session_id = ob.session_id
        WHERE  ob.member_id  = NEW.member_id
          AND  ob.status     = 'booked'
          AND  os.status     = 'scheduled'
          AND  os.session_id <> v_session.session_id
          AND  tstzrange(os.starts_at, os.ends_at, '[)') && tstzrange(v_session.starts_at, v_session.ends_at, '[)')
        LIMIT  1;
        IF v_clash IS NOT NULL THEN
            RAISE EXCEPTION 'Member % is already booked into session %, which overlaps session %', NEW.member_id, v_clash, v_session.session_id
                USING ERRCODE = 'AK013',
                      HINT    = 'Cancel the other booking first, or choose another class.';
        END IF;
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

CREATE FUNCTION akoma.trg_class_session_member_overlap()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_member bigint;
    v_other  bigint;
BEGIN
    IF NEW.status <> 'scheduled'
       OR (NEW.starts_at, NEW.ends_at) IS NOT DISTINCT FROM (OLD.starts_at, OLD.ends_at)
       OR coalesce(akoma.is_legacy_import_staff(akoma.current_actor_staff_id()), false) THEN
        RETURN NEW;
    END IF;

    PERFORM 1
    FROM   akoma.member
    WHERE  member_id IN (SELECT member_id FROM akoma.booking
                         WHERE session_id = NEW.session_id AND status = 'booked')
    ORDER  BY member_id
    FOR NO KEY UPDATE;

    SELECT b.member_id, os.session_id INTO v_member, v_other
    FROM   akoma.booking       b
    JOIN   akoma.booking       ob ON ob.member_id = b.member_id
                                 AND ob.status    = 'booked'
                                 AND ob.session_id <> b.session_id
    JOIN   akoma.class_session os ON os.session_id = ob.session_id
                                 AND os.status     = 'scheduled'
    WHERE  b.session_id = NEW.session_id
      AND  b.status     = 'booked'
      AND  tstzrange(os.starts_at, os.ends_at, '[)') && tstzrange(NEW.starts_at, NEW.ends_at, '[)')
    LIMIT  1;
    IF v_member IS NOT NULL THEN
        RAISE EXCEPTION 'Session % cannot be moved: member % is also booked into session %, which would overlap', NEW.session_id, v_member, v_other
            USING ERRCODE = 'AK013',
                  HINT    = 'Choose another time, or cancel one of the bookings first.';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_class_session_member_overlap
    BEFORE UPDATE OF starts_at, ends_at ON akoma.class_session
    FOR EACH ROW
    EXECUTE FUNCTION akoma.trg_class_session_member_overlap();

COMMENT ON FUNCTION akoma.trg_booking_rules() IS 'Capacity (lock session + count), booking window, cancellation window, one-way status, immutable booking identity, plan on the booking day (AK012), no overlapping bookings per member (AK013); booked_at and cancelled_at stamped by the database (legacy import exempt).';
COMMENT ON FUNCTION akoma.trg_class_session_member_overlap() IS 'AMB-46: rescheduling a class must not give a booked member two overlapping classes (AK013).';

-- ---------------- AMB-47 member delete (as in 16_history_rules.sql) ----------------
DROP TRIGGER trg_member_no_delete ON akoma.member;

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

COMMENT ON TABLE  akoma.member IS 'Studio customers. Anonymised, never deleted, once they have history (AMB-26); only a member created by mistake may be deleted (AMB-47).';
COMMENT ON ROLE akoma_app_role   IS 'Akoma: Java application. DELETE only on unbooked future sessions and members with no history, staff read-only, audit read-only, no member notes.';

-- ---------------- privileges (as in 18_privileges.sql) ----------------
GRANT SELECT, INSERT, UPDATE ON akoma.room TO akoma_app_role;
GRANT DELETE ON akoma.member TO akoma_app_role;

COMMIT;
