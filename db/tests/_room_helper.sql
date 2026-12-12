-- Test helper (AMB-01, AK014): pg_temp.room() creates a new active room and returns its id,
-- so a test session that is in person can name one. Included by _harness.sql and by the
-- standalone suites that create in-person sessions. The function itself is temporary; the
-- room is a row in the caller's transaction (kept where a setup script commits, which happens
-- only in the throw-away akoma_verify). A random name, because several psql sessions may
-- commit rooms in the same database.
CREATE OR REPLACE FUNCTION pg_temp.room() RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_staff  text := current_setting('akoma.actor_staff_id', true);
    v_member text := current_setting('akoma.actor_member_id', true);
    v_room   bigint;
BEGIN
    IF coalesce(v_staff, '') = '' AND coalesce(v_member, '') = '' THEN
        PERFORM set_config('akoma.actor_staff_id',
            (SELECT staff_id FROM akoma.staff WHERE role IN ('owner', 'manager') AND is_active ORDER BY staff_id LIMIT 1)::text, true);
    END IF;
    INSERT INTO akoma.room (name) VALUES ('Test room ' || gen_random_uuid()) RETURNING room_id INTO v_room;
    PERFORM set_config('akoma.actor_staff_id',  coalesce(v_staff, ''),  true);
    PERFORM set_config('akoma.actor_member_id', coalesce(v_member, ''), true);
    RETURN v_room;
END $$;
