-- =====================================================================
-- 014_rooms_required_staff_login.sql  (one-off, for databases built before it)
-- Evaluation of the fixes (2026-12-12, MODEL.md section 17):
--  1. Rooms (AMB-01): a room was optional for every session. Now a new
--     scheduled in-person session, or one changed to in person, must name an
--     active room (AK014); taking the room away from a scheduled in-person
--     session is refused too. Virtual sessions still have no room. Sessions
--     that already have no room (all migrated ones) are kept as they are:
--     no room is invented for them. The legacy import (admin login + system
--     identity) stays exempt.
--  2. Audit actor (D-03): set_actor_staff() let any session name any active
--     staff member. A staff member may now have their OWN database login
--     (akoma.staff.db_login, set by an administrator). A session under that
--     login can act only as that staff member and never as a member; the
--     check is in set_actor_* AND in current_actor_*_id(), because the
--     settings can also be written with set_config(). The shared
--     application login belongs to nobody and still names the person at the
--     desk (audit_log.session_login shows which login it was, 012).
-- Tested by db/tests/system/12_review_fixes_tests.sql (RM-d ... RM-d6) and
-- 15_privacy_fixes_tests.sql (OL-a ... OL-j).
-- A fresh build does NOT need this: db/schema/02_staff.sql,
-- 15_actor_context.sql and 16_history_rules.sql already contain the same
-- column, constraints and functions (checked by
-- db/tests/system/08_fingerprint.sql). No existing row is changed.
-- Needs 012 and 013 to have been applied first.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/014_rooms_required_staff_login.sql
-- One transaction: if anything fails, nothing is changed. Refuses to run twice.
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns
                   WHERE table_schema = 'akoma' AND table_name = 'audit_log' AND column_name = 'session_login') THEN
        RAISE EXCEPTION 'Apply db/dev_changes/012_audit_session_login.sql to database % first', current_database();
    END IF;
    IF to_regclass('legacy.class_bookings') IS NOT NULL
       AND (EXISTS (SELECT 1 FROM legacy.class_bookings WHERE member_name IS NOT NULL OR member_email IS NOT NULL)
            OR EXISTS (SELECT 1 FROM legacy.plan_changes WHERE member_email IS NOT NULL)) THEN
        RAISE EXCEPTION 'Apply db/dev_changes/013_redact_legacy_names_emails.sql to database % first', current_database();
    END IF;
    IF EXISTS (SELECT 1 FROM information_schema.columns
               WHERE table_schema = 'akoma' AND table_name = 'staff' AND column_name = 'db_login') THEN
        RAISE EXCEPTION '014_rooms_required_staff_login.sql has already been applied to database %', current_database();
    END IF;
END
$guard$;

-- ---------------------------------------------------------------- staff login
ALTER TABLE akoma.staff ADD COLUMN db_login text;
ALTER TABLE akoma.staff ADD CONSTRAINT uq_staff_db_login UNIQUE (db_login);
ALTER TABLE akoma.staff ADD CONSTRAINT ck_staff_db_login_format CHECK (db_login ~ '^[a-z_][a-z0-9_]{0,62}$');
COMMENT ON COLUMN akoma.staff.db_login IS 'The staff member''s own database login (optional). A session with this login may act only as this staff member.';

CREATE OR REPLACE FUNCTION akoma.set_actor_staff(p_staff_id bigint)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    v_role   text;
    v_active boolean;
    v_own    bigint;
BEGIN
    SELECT staff_id INTO v_own FROM akoma.staff WHERE db_login = session_user;
    IF v_own IS NOT NULL AND v_own IS DISTINCT FROM p_staff_id THEN
        RAISE EXCEPTION 'Login % belongs to staff member % and can act only as them, not as staff member %', session_user, v_own, p_staff_id
            USING ERRCODE = 'AK008';
    END IF;
    SELECT role, is_active INTO v_role, v_active FROM akoma.staff WHERE staff_id = p_staff_id;
    IF NOT FOUND OR NOT v_active THEN
        RAISE EXCEPTION 'Staff member % does not exist or is inactive', p_staff_id USING ERRCODE = 'AK008';
    END IF;
    -- Only an administrator may act as the system (Legacy import) identity.
    IF v_role = 'system' AND NOT pg_has_role(current_user, 'akoma_admin', 'MEMBER') THEN
        RAISE EXCEPTION 'Only an administrator may act as the system (Legacy import) identity' USING ERRCODE = 'AK008';
    END IF;
    PERFORM set_config('akoma.actor_staff_id',  p_staff_id::text, true);
    PERFORM set_config('akoma.actor_member_id', '',               true);
END;
$$;

CREATE OR REPLACE FUNCTION akoma.set_actor_member(p_member_id bigint)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM akoma.staff WHERE db_login = session_user) THEN
        RAISE EXCEPTION 'Login % is a staff member''s own login and cannot act as a member', session_user
            USING ERRCODE = 'AK008';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM akoma.member WHERE member_id = p_member_id AND status = 'active') THEN
        RAISE EXCEPTION 'Member % does not exist or is not active', p_member_id USING ERRCODE = 'AK008';
    END IF;
    PERFORM set_config('akoma.actor_member_id', p_member_id::text, true);
    PERFORM set_config('akoma.actor_staff_id',  '',                true);
END;
$$;

CREATE OR REPLACE FUNCTION akoma.current_actor_staff_id()
RETURNS bigint LANGUAGE plpgsql STABLE
AS $$
DECLARE
    v_set bigint := NULLIF(current_setting('akoma.actor_staff_id', true), '')::bigint;
    v_own bigint;
BEGIN
    SELECT staff_id INTO v_own FROM akoma.staff WHERE db_login = session_user;
    IF v_own IS NOT NULL AND v_set IS NOT NULL AND v_set <> v_own THEN
        RAISE EXCEPTION 'Login % belongs to staff member % and can act only as them, not as staff member %', session_user, v_own, v_set
            USING ERRCODE = 'AK008';
    END IF;
    RETURN v_set;
END $$;

CREATE OR REPLACE FUNCTION akoma.current_actor_member_id()
RETURNS bigint LANGUAGE plpgsql STABLE
AS $$
DECLARE
    v_set bigint := NULLIF(current_setting('akoma.actor_member_id', true), '')::bigint;
BEGIN
    IF v_set IS NOT NULL AND EXISTS (SELECT 1 FROM akoma.staff WHERE db_login = session_user) THEN
        RAISE EXCEPTION 'Login % is a staff member''s own login and cannot act as a member', session_user
            USING ERRCODE = 'AK008';
    END IF;
    RETURN v_set;
END $$;

COMMENT ON FUNCTION akoma.set_actor_staff(bigint)  IS 'Call at the start of each transaction: the acting staff member (audit). A staff member''s own login can act only as them.';

-- ---------------------------------------------------------------- rooms
CREATE OR REPLACE FUNCTION akoma.trg_class_session_room_available()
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

DROP TRIGGER trg_class_session_room_available ON akoma.class_session;
CREATE TRIGGER trg_class_session_room_available
    BEFORE INSERT OR UPDATE OF room_id, delivery_mode ON akoma.class_session
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_class_session_room_available();

COMMENT ON FUNCTION akoma.trg_class_session_room_available() IS 'AMB-01: a new scheduled in-person session names a room (AK014); a scheduled session is never given an inactive room (AK010); legacy import exempt.';

COMMIT;
