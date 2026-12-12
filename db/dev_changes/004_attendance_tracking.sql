-- =====================================================================
-- 004_attendance_tracking.sql  (one-off, for databases built BEFORE the
-- attendance improvement)
-- Adds attendance tracking - the improvement beyond the brief - to an
-- existing akoma database. A fresh build does NOT need this: the same code is
-- in db/schema/11_audit_log.sql, 17_audit.sql and 20_attendance.sql, and this
-- file is GENERATED from them, so a migrated database has exactly the schema
-- of a fresh build (checked with the Activity 8 fingerprint).
--
--   1. audit_log accepts the two new table names
--   2. trg_audit / trg_actor_accountable know the new actor columns
--   3. attendance, session_register, their rules, the outcome view and the
--      two report functions (20_attendance.sql, unchanged)
--
-- No existing row changes. Existing bookings become "not recorded" (there is
-- no attendance history), never no-shows.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/004_attendance_tracking.sql
-- One transaction: if anything fails, nothing is changed. Refuses to run twice,
-- and refuses to run before 003 (it builds on the 003 accountability trigger).
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF to_regclass('akoma.attendance') IS NOT NULL THEN
        RAISE EXCEPTION '004_attendance_tracking.sql has already been applied to database %', current_database();
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'akoma' AND p.proname = 'trg_actor_accountable') THEN
        RAISE EXCEPTION 'Apply db/dev_changes/003_verification_defect_fixes.sql first';
    END IF;
END
$guard$;

-- ---------------- 1. audit_log: the two new entity names (as in 11_audit_log.sql) ----------------
ALTER TABLE akoma.audit_log DROP CONSTRAINT ck_audit_log_entity_name;
ALTER TABLE akoma.audit_log ADD CONSTRAINT ck_audit_log_entity_name CHECK (entity_name IN (
        'staff', 'trainer', 'member', 'membership_plan', 'plan_price',
        'membership_period', 'class_type', 'class_session', 'booking', 'member_note',
        'attendance', 'session_register'));

-- ---------------- 2. actor resolution for the new tables (bodies from 17_audit.sql) ----------------
CREATE OR REPLACE FUNCTION akoma.trg_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, akoma
AS $$
DECLARE
    v_pk      text  := TG_ARGV[0];          -- primary key column of the audited table
    v_old     jsonb;
    v_new     jsonb;
    v_row     jsonb;
    v_staff   bigint;
    v_member  bigint;
    v_changed boolean;
BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') THEN v_old := to_jsonb(OLD); END IF;
    IF TG_OP IN ('INSERT', 'UPDATE') THEN v_new := to_jsonb(NEW); END IF;

    -- An UPDATE that changed nothing is not a change.
    IF TG_OP = 'UPDATE' AND v_old = v_new THEN
        RETURN NULL;
    END IF;
    v_row := coalesce(v_new, v_old);

    -- 1. actor recorded on the row itself
    IF TG_TABLE_NAME = 'booking' THEN
        IF TG_OP = 'INSERT' THEN
            v_staff  := (v_new ->> 'booked_by_staff_id')::bigint;
            v_member := (v_new ->> 'booked_by_member_id')::bigint;
        ELSIF TG_OP = 'UPDATE' AND v_old ->> 'status' = 'booked' AND v_new ->> 'status' = 'cancelled' THEN
            v_staff  := (v_new ->> 'cancelled_by_staff_id')::bigint;
            v_member := (v_new ->> 'cancelled_by_member_id')::bigint;
        END IF;
    ELSIF TG_TABLE_NAME = 'class_session' THEN
        IF TG_OP = 'INSERT' THEN
            v_staff := (v_new ->> 'created_by_staff_id')::bigint;
        ELSIF TG_OP = 'UPDATE' AND v_old ->> 'status' = 'scheduled' AND v_new ->> 'status' = 'cancelled' THEN
            v_staff := (v_new ->> 'cancelled_by_staff_id')::bigint;
        END IF;
    ELSIF TG_TABLE_NAME IN ('plan_price', 'membership_period') AND TG_OP = 'INSERT' THEN
        v_staff := (v_new ->> 'recorded_by_staff_id')::bigint;
    ELSIF TG_TABLE_NAME = 'member_note' AND TG_OP = 'INSERT' THEN
        v_staff := (v_new ->> 'written_by_staff_id')::bigint;
    ELSIF TG_TABLE_NAME = 'attendance' THEN                 -- improvement (20_attendance.sql)
        v_staff := (v_new ->> CASE TG_OP WHEN 'INSERT' THEN 'checked_in_by_staff_id' ELSE 'voided_by_staff_id' END)::bigint;
    ELSIF TG_TABLE_NAME = 'session_register' AND TG_OP = 'INSERT' THEN
        v_staff := (v_new ->> 'closed_by_staff_id')::bigint;
    END IF;

    -- 2. otherwise the transaction's actor
    IF v_staff IS NULL AND v_member IS NULL THEN
        v_staff  := akoma.current_actor_staff_id();
        v_member := akoma.current_actor_member_id();
    END IF;

    -- 3. otherwise refuse (AUD-08)
    IF num_nonnulls(v_staff, v_member) <> 1 THEN
        RAISE EXCEPTION 'No identifiable actor for % on %: call akoma.set_actor_staff() or akoma.set_actor_member() first in this transaction',
            lower(TG_OP), TG_TABLE_NAME
            USING ERRCODE = 'AK008';
    END IF;

    -- Privacy
    IF TG_TABLE_NAME = 'member_note' THEN
        v_old := NULL;
        v_new := NULL;
    ELSIF TG_TABLE_NAME = 'member' THEN
        v_old := v_old - ARRAY['full_name', 'email', 'phone'];
        v_new := v_new - ARRAY['full_name', 'email', 'phone'];
        -- Only an UPDATE has a "before" to compare with.
        IF TG_OP = 'UPDATE' THEN
            v_changed := (OLD.full_name, OLD.email, OLD.phone) IS DISTINCT FROM (NEW.full_name, NEW.email, NEW.phone);
            v_new := v_new || jsonb_build_object('personal_details_changed', v_changed);
        END IF;
    END IF;

    INSERT INTO akoma.audit_log (entity_name, record_id, action,
                                 changed_by_staff_id, changed_by_member_id,
                                 old_values, new_values)
    VALUES (TG_TABLE_NAME, (v_row ->> v_pk)::bigint, lower(TG_OP),
            v_staff, v_member, v_old, v_new);

    RETURN NULL;   -- AFTER trigger: return value ignored
END;
$$;

CREATE OR REPLACE FUNCTION akoma.trg_actor_accountable()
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
        WHEN TG_TABLE_NAME = 'attendance' AND TG_OP = 'INSERT' THEN 'checked_in_by_staff_id'      -- improvement
        WHEN TG_TABLE_NAME = 'attendance' AND TG_OP = 'UPDATE' THEN 'voided_by_staff_id'
        WHEN TG_TABLE_NAME = 'session_register' AND TG_OP = 'INSERT' THEN 'closed_by_staff_id'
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

-- ---------------- 3. attendance (body of 20_attendance.sql) ----------------

-- ---------------------------------------------------------------- tables
CREATE TABLE akoma.attendance (
    booking_id              bigint      NOT NULL,
    checked_in_at           timestamptz NOT NULL DEFAULT now(),
    checked_in_by_staff_id  bigint      NOT NULL,
    voided_at               timestamptz,
    voided_by_staff_id      bigint,
    void_reason             text,

    CONSTRAINT pk_attendance PRIMARY KEY (booking_id),            -- at most one check-in per booking
    CONSTRAINT fk_attendance_booking FOREIGN KEY (booking_id)
        REFERENCES akoma.booking (booking_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_attendance_checked_in_by FOREIGN KEY (checked_in_by_staff_id)
        REFERENCES akoma.staff (staff_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_attendance_voided_by FOREIGN KEY (voided_by_staff_id)
        REFERENCES akoma.staff (staff_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    -- a void is all-or-nothing: when, who and why
    CONSTRAINT ck_attendance_void_consistent CHECK (
           (voided_at IS NULL AND voided_by_staff_id IS NULL AND void_reason IS NULL)
        OR (voided_at IS NOT NULL AND voided_by_staff_id IS NOT NULL AND void_reason IS NOT NULL)),
    CONSTRAINT ck_attendance_void_reason_not_blank CHECK (btrim(void_reason) <> ''),
    CONSTRAINT ck_attendance_voided_after_check_in CHECK (voided_at >= checked_in_at)
);

CREATE TABLE akoma.session_register (
    session_id          bigint      NOT NULL,
    closed_at           timestamptz NOT NULL DEFAULT now(),
    closed_by_staff_id  bigint      NOT NULL,

    CONSTRAINT pk_session_register PRIMARY KEY (session_id),      -- a register is closed once
    CONSTRAINT fk_session_register_session FOREIGN KEY (session_id)
        REFERENCES akoma.class_session (session_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_session_register_closed_by FOREIGN KEY (closed_by_staff_id)
        REFERENCES akoma.staff (staff_id) ON DELETE RESTRICT ON UPDATE RESTRICT
);

COMMENT ON TABLE akoma.attendance IS 'Improvement: one check-in per booking (who checked the member in, when). Voided, never edited or deleted.';
COMMENT ON TABLE akoma.session_register IS 'Improvement: the register of a class is closed once; after that a missing check-in is a no-show.';
COMMENT ON COLUMN akoma.attendance.void_reason IS 'Why an owner/manager voided a mistaken check-in (required with voided_at / voided_by).';

-- ---------------------------------------------------------------- check-in rules
CREATE FUNCTION akoma.trg_attendance_rules()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_legacy   boolean := akoma.is_legacy_import_staff(NEW.checked_in_by_staff_id);
    v_status   text;
    v_session  akoma.class_session%ROWTYPE;
BEGIN
    -- Lock the BOOKING (a concurrent cancellation waits, then sees the check-in)
    -- and SHARE-lock the SESSION (a concurrent register close waits).
    SELECT b.status INTO v_status FROM akoma.booking b WHERE b.booking_id = NEW.booking_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN NEW;                       -- let fk_attendance_booking report it
    END IF;
    SELECT s.* INTO v_session FROM akoma.class_session s
    WHERE  s.session_id = (SELECT session_id FROM akoma.booking WHERE booking_id = NEW.booking_id)
    FOR SHARE;

    IF v_status <> 'booked' THEN
        RAISE EXCEPTION 'Booking % is cancelled; only an active booking can be checked in', NEW.booking_id
            USING ERRCODE = 'AK011';
    END IF;
    IF v_session.status <> 'scheduled' THEN
        RAISE EXCEPTION 'Session % is cancelled; nobody can be checked in', v_session.session_id
            USING ERRCODE = 'AK011';
    END IF;
    IF EXISTS (SELECT 1 FROM akoma.session_register r WHERE r.session_id = v_session.session_id) THEN
        RAISE EXCEPTION 'The register of session % is closed; ask an owner or manager', v_session.session_id
            USING ERRCODE = 'AK011';
    END IF;

    IF NOT v_legacy THEN
        IF num_nonnulls(NEW.voided_at, NEW.voided_by_staff_id, NEW.void_reason) > 0 THEN
            RAISE EXCEPTION 'A check-in cannot be recorded as already voided'
                USING ERRCODE = 'AK011';
        END IF;
        NEW.checked_in_at := now();       -- the database, not the client, records the time
        IF now() < v_session.starts_at - interval '30 minutes' THEN
            RAISE EXCEPTION 'Session % starts at %: check-in opens 30 minutes before', v_session.session_id, v_session.starts_at
                USING ERRCODE = 'AK011';
        END IF;
        IF now() > v_session.ends_at THEN
            RAISE EXCEPTION 'Session % ended at %: too late to check in', v_session.session_id, v_session.ends_at
                USING ERRCODE = 'AK011';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_attendance_rules
    BEFORE INSERT ON akoma.attendance
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_attendance_rules();

-- ---------------------------------------------------------------- void (the only change ever allowed)
CREATE FUNCTION akoma.trg_attendance_void()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_role text;
BEGIN
    IF NEW.booking_id             IS DISTINCT FROM OLD.booking_id
    OR NEW.checked_in_at          IS DISTINCT FROM OLD.checked_in_at
    OR NEW.checked_in_by_staff_id IS DISTINCT FROM OLD.checked_in_by_staff_id THEN
        RAISE EXCEPTION 'Check-in of booking % cannot be edited; void it instead', OLD.booking_id
            USING ERRCODE = 'AK006';
    END IF;
    IF OLD.voided_at IS NOT NULL THEN
        RAISE EXCEPTION 'Check-in of booking % is already voided', OLD.booking_id
            USING ERRCODE = 'AK006';
    END IF;
    IF NEW.voided_by_staff_id IS NULL THEN
        RAISE EXCEPTION 'The only change to a check-in is a void (who, why)'
            USING ERRCODE = 'AK006';
    END IF;
    SELECT role INTO v_role FROM akoma.staff WHERE staff_id = NEW.voided_by_staff_id;
    IF NOT akoma.is_legacy_import_staff(NEW.voided_by_staff_id) THEN
        IF v_role IS NULL OR v_role NOT IN ('owner', 'manager') THEN
            RAISE EXCEPTION 'Only an owner or manager may void a check-in'
                USING ERRCODE = 'AK011';
        END IF;
        NEW.voided_at := now();
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_attendance_void
    BEFORE UPDATE ON akoma.attendance
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_attendance_void();

-- ---------------------------------------------------------------- register
CREATE FUNCTION akoma.trg_session_register_rules()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    v_session akoma.class_session%ROWTYPE;
BEGIN
    IF TG_OP = 'UPDATE' THEN
        RAISE EXCEPTION 'The register of session % is closed and final', OLD.session_id
            USING ERRCODE = 'AK006';
    END IF;
    -- Lock the session: waits for any check-in in progress (they hold FOR SHARE).
    SELECT * INTO v_session FROM akoma.class_session WHERE session_id = NEW.session_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN NEW;                       -- let fk_session_register_session report it
    END IF;
    IF v_session.status <> 'scheduled' THEN
        RAISE EXCEPTION 'Session % is cancelled; there is no register to close', NEW.session_id
            USING ERRCODE = 'AK011';
    END IF;
    IF NOT akoma.is_legacy_import_staff(NEW.closed_by_staff_id) THEN
        NEW.closed_at := now();
        IF now() < v_session.starts_at THEN
            RAISE EXCEPTION 'Session % has not started (starts %); the register can be closed once it has', NEW.session_id, v_session.starts_at
                USING ERRCODE = 'AK011';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_session_register_rules
    BEFORE INSERT OR UPDATE ON akoma.session_register
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_session_register_rules();

-- ---------------------------------------------------------------- consistency with bookings and sessions
-- A member who has been checked in cannot then have the booking cancelled,
-- and a class with check-ins or a closed register cannot be cancelled.
CREATE FUNCTION akoma.trg_attendance_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_TABLE_NAME = 'booking' THEN
        IF OLD.status = 'booked' AND NEW.status = 'cancelled'
           AND EXISTS (SELECT 1 FROM akoma.attendance a WHERE a.booking_id = OLD.booking_id AND a.voided_at IS NULL) THEN
            RAISE EXCEPTION 'Booking % has been checked in and cannot be cancelled', OLD.booking_id
                USING ERRCODE = 'AK011';
        END IF;
    ELSE   -- class_session
        IF OLD.status = 'scheduled' AND NEW.status = 'cancelled'
           AND (EXISTS (SELECT 1 FROM akoma.session_register r WHERE r.session_id = OLD.session_id)
             OR EXISTS (SELECT 1 FROM akoma.attendance a JOIN akoma.booking b ON b.booking_id = a.booking_id
                        WHERE b.session_id = OLD.session_id AND a.voided_at IS NULL)) THEN
            RAISE EXCEPTION 'Session % has check-ins or a closed register and cannot be cancelled', OLD.session_id
                USING ERRCODE = 'AK011';
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_booking_attendance_guard
    BEFORE UPDATE OF status ON akoma.booking
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_attendance_guard();
CREATE TRIGGER trg_class_session_attendance_guard
    BEFORE UPDATE OF status ON akoma.class_session
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_attendance_guard();

-- ---------------------------------------------------------------- history, audit, accountability (same as every table)
CREATE TRIGGER trg_attendance_no_delete BEFORE DELETE ON akoma.attendance
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_refuse_delete('void the check-in instead');
CREATE TRIGGER trg_session_register_no_delete BEFORE DELETE ON akoma.session_register
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_refuse_delete('a closed register is final');
CREATE TRIGGER trg_audit_attendance AFTER INSERT OR UPDATE OR DELETE ON akoma.attendance
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('booking_id');
CREATE TRIGGER trg_audit_session_register AFTER INSERT OR UPDATE OR DELETE ON akoma.session_register
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('session_id');
CREATE TRIGGER trg_actor_accountable BEFORE INSERT OR UPDATE ON akoma.attendance
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_actor_accountable();
CREATE TRIGGER trg_actor_accountable BEFORE INSERT ON akoma.session_register
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_actor_accountable();

-- ---------------------------------------------------------------- the derived outcome, in one place
-- Every report and screen reads attendance through this view, so "no-show"
-- is defined once. security_invoker: the caller's own rights apply.
CREATE VIEW akoma.v_booking_attendance WITH (security_invoker = true) AS
SELECT b.booking_id,
       b.member_id,
       b.session_id,
       s.class_type_id,
       s.trainer_id,
       s.starts_at,
       CASE WHEN a.voided_at IS NULL THEN a.checked_in_at END AS checked_in_at,
       r.closed_at                                           AS register_closed_at,
       CASE
           WHEN b.status = 'cancelled'                         THEN 'cancelled booking'
           WHEN s.status = 'cancelled'                         THEN 'class cancelled'
           WHEN a.booking_id IS NOT NULL AND a.voided_at IS NULL THEN 'attended'
           WHEN r.session_id IS NOT NULL                       THEN 'no-show'
           WHEN s.starts_at > now()                            THEN 'upcoming'
           ELSE                                                     'not recorded'
       END                                                   AS outcome
FROM       akoma.booking          b
JOIN       akoma.class_session    s ON s.session_id = b.session_id
LEFT JOIN  akoma.attendance       a ON a.booking_id = b.booking_id
LEFT JOIN  akoma.session_register r ON r.session_id = b.session_id;

COMMENT ON VIEW akoma.v_booking_attendance IS 'Improvement: attendance outcome per booking - attended | no-show | upcoming | not recorded | cancelled booking | class cancelled.';

-- ---------------------------------------------------------------- the two reports, as functions
-- Functions (not loose SQL) so that the tests can assert their numbers, the
-- Java layer can call them with parameters, and sql/attendance_report.sql is
-- a two-line call. Period = class start in [p_from, p_to).
CREATE FUNCTION akoma.attendance_by_member(p_from timestamptz, p_to timestamptz)
RETURNS TABLE (member_id bigint, full_name text, recorded_classes bigint, attended bigint, no_shows bigint,
               no_show_rate_pct numeric, last_attended_at timestamptz, not_recorded bigint, follow_up text)
LANGUAGE sql STABLE
AS $$
    WITH per_member AS (
        SELECT m.member_id,
               m.full_name,
               count(*) FILTER (WHERE v.outcome IN ('attended', 'no-show')) AS recorded_classes,
               count(*) FILTER (WHERE v.outcome = 'attended')               AS attended,
               count(*) FILTER (WHERE v.outcome = 'no-show')                AS no_shows,
               max(v.checked_in_at)                                         AS last_attended_at,
               count(*) FILTER (WHERE v.outcome = 'not recorded')           AS not_recorded
        FROM      akoma.member m
        LEFT JOIN akoma.v_booking_attendance v            -- LEFT JOIN: members with no bookings stay in
               ON v.member_id = m.member_id
              AND v.starts_at >= p_from
              AND v.starts_at <  p_to
        WHERE m.status = 'active'
        GROUP BY m.member_id, m.full_name
    )
    SELECT member_id, full_name, recorded_classes, attended, no_shows,
           round(100.0 * no_shows / nullif(recorded_classes, 0), 1),
           last_attended_at, not_recorded,
           CASE
               WHEN recorded_classes = 0             THEN 'nothing recorded'
               WHEN attended = 0                     THEN 'booked but never came'
               WHEN no_shows * 2 >= recorded_classes THEN 'frequent no-shows'
               ELSE                                       'attending'
           END
    FROM per_member;
$$;

CREATE FUNCTION akoma.attendance_by_class(p_from timestamptz, p_to timestamptz)
RETURNS TABLE (session_id bigint, class text, starts_at timestamptz, capacity integer, booked bigint,
               attended bigint, no_shows bigint, register text, places_lost_in_full_class bigint)
LANGUAGE sql STABLE
AS $$
    SELECT s.session_id,
           ct.name,
           s.starts_at,
           s.capacity,
           count(v.booking_id) FILTER (WHERE v.outcome NOT IN ('cancelled booking', 'class cancelled')),
           count(*) FILTER (WHERE v.outcome = 'attended'),
           count(*) FILTER (WHERE v.outcome = 'no-show'),
           CASE WHEN r.session_id IS NULL THEN 'not recorded' ELSE 'closed' END,
           -- a no-show in a FULL class is a place someone else could have had
           CASE WHEN count(v.booking_id) FILTER (WHERE v.outcome NOT IN ('cancelled booking', 'class cancelled')) >= s.capacity
                THEN count(*) FILTER (WHERE v.outcome = 'no-show') ELSE 0 END
    FROM      akoma.class_session s
    JOIN      akoma.class_type ct          ON ct.class_type_id = s.class_type_id
    LEFT JOIN akoma.session_register r     ON r.session_id = s.session_id
    LEFT JOIN akoma.v_booking_attendance v ON v.session_id = s.session_id   -- LEFT JOIN: empty classes stay in
    WHERE s.status = 'scheduled'
      AND s.starts_at >= p_from
      AND s.starts_at <  p_to
    GROUP BY s.session_id, ct.name, s.starts_at, s.capacity, r.session_id;
$$;

COMMENT ON FUNCTION akoma.attendance_by_member(timestamptz, timestamptz) IS 'Improvement: attended / no-shows / rate / last attended per active member; members with nothing in the period included.';
COMMENT ON FUNCTION akoma.attendance_by_class(timestamptz, timestamptz) IS 'Improvement: booked / attended / no-shows per scheduled class, and places lost to no-shows in full classes; empty classes included.';

-- ---------------------------------------------------------------- privileges (same pattern as script 18)
GRANT SELECT, INSERT ON akoma.attendance, akoma.session_register TO akoma_app_role;
GRANT UPDATE (voided_at, voided_by_staff_id, void_reason) ON akoma.attendance TO akoma_app_role;   -- voiding only
GRANT SELECT ON akoma.v_booking_attendance TO akoma_app_role;


COMMIT;
