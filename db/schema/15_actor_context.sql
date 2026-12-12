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

-- Own logins (evaluation, 2026-12-12, D-03): if the connected login
-- (session_user, which SET ROLE does not change) is a staff member's own
-- login (akoma.staff.db_login), that session may act only as that staff
-- member: naming anyone else, or a member, is refused (AK008). The shared
-- application login belongs to nobody, so it still names the person at the
-- desk; audit_log.session_login records which login was used.
CREATE FUNCTION akoma.set_actor_staff(p_staff_id bigint)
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

CREATE FUNCTION akoma.set_actor_member(p_member_id bigint)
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

-- The readers check the own-login binding as well: the settings can also be
-- written directly with set_config(), which does not go through
-- set_actor_staff, so the check has to be where the actor is read.
CREATE FUNCTION akoma.current_actor_staff_id()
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

CREATE FUNCTION akoma.current_actor_member_id()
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

COMMENT ON FUNCTION akoma.set_actor_staff(bigint)  IS 'Call at the start of each transaction: the acting staff member (audit). A staff member''s own login can act only as them.';
COMMENT ON FUNCTION akoma.set_actor_member(bigint) IS 'Call at the start of each transaction: the acting member (audit).';

COMMIT;
