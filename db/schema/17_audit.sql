-- =====================================================================
-- 17_audit.sql   (Activity 5 - who changed what, and when)
--
-- One AFTER trigger function, attached here to the 10 core tables (and to the
-- 2 attendance tables in 20_attendance.sql, 12 in all). For every
-- inserted, updated or deleted row it writes one audit_log row in the SAME
-- transaction: if the change rolls back, so does its audit row; if the audit
-- row cannot be written (no actor), the change itself is refused (AUD-08).
--
-- Who is the actor?
--   1. a fact on the row itself, when the row records it
--      (booked_by / cancelled_by / recorded_by / created_by / written_by)
--   2. otherwise the transaction's actor (akoma.set_actor_staff / _member)
--   3. otherwise: refuse with AK008
--
-- Privacy:
--   member_note : no values copied at all (MODEL sec. 11 point 4)
--   member      : name, email and phone are NOT copied; only whether they
--                 changed - otherwise anonymising a member would leave their
--                 details behind in the audit log (AMB-26)
--
-- Protection of the log:
--   * the trigger function is SECURITY DEFINER: it runs with its owner's
--     rights, so the application can have NO insert right on audit_log and
--     still have every change logged
--   * BEFORE UPDATE/DELETE and BEFORE TRUNCATE triggers refuse any change
--   * script 18 gives applications SELECT only
--
-- Bootstrap: the very first staff row needs an actor, but actors are staff
-- rows. So the single "Legacy import" system row is created HERE, before the
-- audit triggers exist. It is the only row the schema itself creates.
-- =====================================================================
BEGIN;

INSERT INTO akoma.staff (full_name, role)
SELECT 'Legacy import', 'system'
WHERE  NOT EXISTS (SELECT 1 FROM akoma.staff WHERE role = 'system');

CREATE FUNCTION akoma.trg_audit()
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

-- Attach to every audited table (argument = its primary key column).
CREATE TRIGGER trg_audit_staff             AFTER INSERT OR UPDATE OR DELETE ON akoma.staff
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('staff_id');
CREATE TRIGGER trg_audit_trainer           AFTER INSERT OR UPDATE OR DELETE ON akoma.trainer
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('trainer_id');
CREATE TRIGGER trg_audit_member            AFTER INSERT OR UPDATE OR DELETE ON akoma.member
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('member_id');
CREATE TRIGGER trg_audit_membership_plan   AFTER INSERT OR UPDATE OR DELETE ON akoma.membership_plan
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('plan_id');
CREATE TRIGGER trg_audit_plan_price        AFTER INSERT OR UPDATE OR DELETE ON akoma.plan_price
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('plan_price_id');
CREATE TRIGGER trg_audit_membership_period AFTER INSERT OR UPDATE OR DELETE ON akoma.membership_period
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('period_id');
CREATE TRIGGER trg_audit_class_type        AFTER INSERT OR UPDATE OR DELETE ON akoma.class_type
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('class_type_id');
CREATE TRIGGER trg_audit_room              AFTER INSERT OR UPDATE OR DELETE ON akoma.room
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('room_id');
CREATE TRIGGER trg_audit_class_session     AFTER INSERT OR UPDATE OR DELETE ON akoma.class_session
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('session_id');
CREATE TRIGGER trg_audit_booking           AFTER INSERT OR UPDATE OR DELETE ON akoma.booking
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('booking_id');
CREATE TRIGGER trg_audit_member_note       AFTER INSERT OR UPDATE OR DELETE ON akoma_private.member_note
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit('note_id');

-- Protect the log itself.
CREATE FUNCTION akoma.trg_audit_log_protect()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    RAISE EXCEPTION 'The audit log is append-only: % is not allowed', TG_OP USING ERRCODE = 'AK009';
END;
$$;

CREATE TRIGGER trg_audit_log_no_update_delete
    BEFORE UPDATE OR DELETE ON akoma.audit_log
    FOR EACH ROW EXECUTE FUNCTION akoma.trg_audit_log_protect();
CREATE TRIGGER trg_audit_log_no_truncate
    BEFORE TRUNCATE ON akoma.audit_log
    FOR EACH STATEMENT EXECUTE FUNCTION akoma.trg_audit_log_protect();

COMMENT ON FUNCTION akoma.trg_audit() IS 'Writes one audit_log row per changed row. SECURITY DEFINER so applications need no write access to audit_log.';

COMMIT;
