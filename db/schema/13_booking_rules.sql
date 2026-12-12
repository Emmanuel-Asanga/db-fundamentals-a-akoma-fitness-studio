-- =====================================================================
-- 13_booking_rules.sql   (Activity 4 - cross-row business rules)
--
-- Rules a CHECK cannot express, because they need OTHER rows, the OLD
-- version of a row, or the clock:
--   CAP-01/04  active bookings never exceed session capacity, also when two
--              people book the last place at the same moment
--   CAP-06     capacity never lowered below the active bookings
--   AMB-36     book only scheduled sessions that have not started
--   AMB-22     cancel only before the session starts
--   CAP-07     status only booked -> cancelled (no revival)
--   BKG-06     a booking never moves to another member or session
--   PLN-09     a new booking needs a plan on the day it is made (AMB-15,
--              database rule since 2026-12-12)
--   AMB-46     a member never holds two active bookings for classes that
--              overlap in time (checked on booking and on rescheduling)
--
-- Mechanism: BEFORE triggers. A trigger runs inside the database for EVERY
-- insert/update, whichever program sends it (Java, psql, a future app), so
-- the rule cannot be skipped by forgetting to call a function.
--
-- Capacity method (MODEL sec. 9, option A "lock the session, then count"):
--   1. SELECT ... FOR UPDATE on the session row  -> a second booking for the
--      SAME session waits here until the first transaction commits/rolls back
--   2. count active bookings (a fresh count, which now includes the first one)
--   3. refuse if the session is full
--   Bookings for DIFFERENT sessions lock different rows and never wait.
--
-- Error codes (SQLSTATE) so Java can react precisely:
--   AK001 session full            AK002 session not bookable / cancellable
--   AK003 booking change refused  AK004 capacity below active bookings
--   AK005 unsafe isolation level
--   AK012 no plan on the booking day  AK013 member already booked at that time
--   (Phase 9 fix DEF-05/OBS-16: the database also stamps cancelled_at.)
-- =====================================================================
BEGIN;

-- ---------------------------------------------------------------------
-- Helper: is a staff id the single "system" (Legacy import) identity?
-- Used for decision Q3: only the legacy import may record bookings for
-- sessions that are already in the past.
-- ---------------------------------------------------------------------
CREATE FUNCTION akoma.is_legacy_import_staff(p_staff_id bigint)
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
    SELECT EXISTS (SELECT 1 FROM akoma.staff
                   WHERE staff_id = p_staff_id AND role = 'system');
$$;

-- ---------------------------------------------------------------------
-- Guard: refuse REPEATABLE READ for capacity-sensitive changes.
-- Why: under REPEATABLE READ a transaction keeps the snapshot taken at its
-- first statement. After waiting for the session lock it would still count
-- the OLD number of bookings and could overfill the class. READ COMMITTED
-- (PostgreSQL's default) re-counts after the wait; SERIALIZABLE detects the
-- conflict and aborts one transaction. Both are safe.
-- ---------------------------------------------------------------------
CREATE FUNCTION akoma.assert_safe_isolation()
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    IF current_setting('transaction_isolation') = 'repeatable read' THEN
        RAISE EXCEPTION 'Bookings and capacity changes must run in READ COMMITTED or SERIALIZABLE, not REPEATABLE READ'
            USING ERRCODE = 'AK005';
    END IF;
END;
$$;

-- ---------------------------------------------------------------------
-- Trigger function on akoma.booking (BEFORE INSERT OR UPDATE)
-- ---------------------------------------------------------------------
CREATE FUNCTION akoma.trg_booking_rules()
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

CREATE TRIGGER trg_booking_rules
    BEFORE INSERT OR UPDATE ON akoma.booking
    FOR EACH ROW
    EXECUTE FUNCTION akoma.trg_booking_rules();

-- ---------------------------------------------------------------------
-- Trigger function on akoma.class_session (BEFORE UPDATE OF capacity)
-- CAP-06: capacity can be raised freely, but never lowered below the
-- number of active bookings. The UPDATE itself already holds the lock on
-- the session row, so bookings for this session wait meanwhile.
-- ---------------------------------------------------------------------
CREATE FUNCTION akoma.trg_class_session_capacity()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_active integer;
BEGIN
    IF NEW.capacity < OLD.capacity THEN
        PERFORM akoma.assert_safe_isolation();
        SELECT count(*) INTO v_active
        FROM   akoma.booking
        WHERE  session_id = NEW.session_id AND status = 'booked';
        IF NEW.capacity < v_active THEN
            RAISE EXCEPTION 'Capacity of session % cannot be lowered to %: % places are already booked', NEW.session_id, NEW.capacity, v_active
                USING ERRCODE = 'AK004';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_class_session_capacity
    BEFORE UPDATE OF capacity ON akoma.class_session
    FOR EACH ROW
    EXECUTE FUNCTION akoma.trg_class_session_capacity();

-- ---------------------------------------------------------------------
-- Trigger function on akoma.class_session (BEFORE UPDATE OF starts_at, ends_at)
-- AMB-46: moving a class must not give any of its booked members two
-- overlapping classes. The members' rows are locked (in member_id order, so
-- two reschedules cannot deadlock) for the same reason as in
-- trg_booking_rules. Legacy import exempt.
-- ---------------------------------------------------------------------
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
COMMENT ON FUNCTION akoma.trg_class_session_capacity() IS 'CAP-06: capacity never below active bookings.';
COMMENT ON FUNCTION akoma.trg_class_session_member_overlap() IS 'AMB-46: rescheduling a class must not give a booked member two overlapping classes (AK013).';

COMMIT;
