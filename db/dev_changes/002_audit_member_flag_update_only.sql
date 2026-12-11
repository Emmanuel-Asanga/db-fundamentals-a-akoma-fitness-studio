-- =====================================================================
-- 002_audit_member_flag_update_only.sql  (one-off, already-built databases only)
-- Fix found reviewing test U1 (2026-12-11 16:51): the member audit row of an
-- INSERT carried "personal_details_changed": true, which is meaningless (there
-- is no "before"). The flag is now added to UPDATE rows only.
-- A fresh build does NOT need this: 17_audit.sql already holds this version.
-- CREATE OR REPLACE swaps the function body; the 10 triggers keep using it.
-- No data is changed; audit rows already written stay as they are.
-- =====================================================================
BEGIN;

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

COMMIT;
