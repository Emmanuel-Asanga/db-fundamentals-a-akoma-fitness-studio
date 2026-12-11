-- =====================================================================
-- 15_actor_context.sql   (Activity 5)
-- "Who is doing this?" for the audit log (AUD-01, AUD-08).
-- The application calls ONE of these at the start of every transaction:
--     SELECT akoma.set_actor_staff(<staff_id>);    -- front desk, manager...
--     SELECT akoma.set_actor_member(<member_id>);  -- member acting online
-- The value is stored in a transaction-local setting (set_config(..., true)):
-- it disappears at COMMIT/ROLLBACK, so one request can never leak its actor
-- into the next request on a pooled connection.
-- IMPORTANT for Java: this only works inside an explicit transaction
-- (autocommit OFF). In autocommit mode the setting ends immediately.
-- =====================================================================
BEGIN;

CREATE FUNCTION akoma.set_actor_staff(p_staff_id bigint)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    v_role   text;
    v_active boolean;
BEGIN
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

CREATE FUNCTION akoma.set_actor_member(p_member_id bigint)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM akoma.member WHERE member_id = p_member_id AND status = 'active') THEN
        RAISE EXCEPTION 'Member % does not exist or is not active', p_member_id USING ERRCODE = 'AK008';
    END IF;
    PERFORM set_config('akoma.actor_member_id', p_member_id::text, true);
    PERFORM set_config('akoma.actor_staff_id',  '',                true);
END;
$$;

CREATE FUNCTION akoma.current_actor_staff_id()
RETURNS bigint LANGUAGE sql STABLE
AS $$ SELECT NULLIF(current_setting('akoma.actor_staff_id', true), '')::bigint; $$;

CREATE FUNCTION akoma.current_actor_member_id()
RETURNS bigint LANGUAGE sql STABLE
AS $$ SELECT NULLIF(current_setting('akoma.actor_member_id', true), '')::bigint; $$;

-- Tighten the legacy exemption from 13_booking_rules.sql (closes the known
-- limitation recorded in Activity 4): naming the system staff row is no
-- longer enough - the connected database user must ALSO be an administrator.
CREATE OR REPLACE FUNCTION akoma.is_legacy_import_staff(p_staff_id bigint)
RETURNS boolean
LANGUAGE sql
STABLE
AS $$
    SELECT pg_has_role(current_user, 'akoma_admin', 'MEMBER')
       AND EXISTS (SELECT 1 FROM akoma.staff WHERE staff_id = p_staff_id AND role = 'system');
$$;

COMMENT ON FUNCTION akoma.set_actor_staff(bigint)  IS 'Call at the start of each transaction: the acting staff member (audit).';
COMMENT ON FUNCTION akoma.set_actor_member(bigint) IS 'Call at the start of each transaction: the acting member (audit).';

COMMIT;
