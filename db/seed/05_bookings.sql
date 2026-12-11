-- =====================================================================
-- 05_bookings.sql - every CSV booking is OFFERED to the database, one at a
-- time in booking_id order, through the real triggers and constraints.
-- Each attempt runs in its own savepoint (the inner BEGIN ... EXCEPTION):
-- a refused booking is undone completely (no booking, no audit row) and
-- its refusal is written to legacy.booking_import_result. Nothing is
-- silently dropped; the database - not this script - decides.
--   booked_at        = session start (A2, AMB-06)
--   booked_by        = Legacy import (original booker unknown, AMB-29)
--   legacy_booking_id = CSV booking_id
-- Expected: 94 refused (session full, AK001), 95 refused (Kwame already
-- holds booking 6 in that session, unique index 23505).
-- =====================================================================
DO $$
DECLARE
    r         record;
    v_sys     bigint;
    v_member  bigint;
    v_session bigint;
    v_start   timestamptz;
    v_id      bigint;
    v_state   text;
    v_msg     text;
BEGIN
    SELECT staff_id INTO v_sys FROM akoma.staff WHERE role = 'system';

    FOR r IN SELECT * FROM legacy.class_bookings ORDER BY booking_id::integer LOOP
        v_member := NULL; v_session := NULL; v_start := NULL;
        SELECT member_id INTO v_member FROM akoma.member WHERE email = lower(btrim(r.member_email));
        SELECT cs.session_id, cs.starts_at INTO v_session, v_start
        FROM   akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id)
        WHERE  ct.name = btrim(r.class_name)
          AND  cs.starts_at = r.class_datetime::timestamp AT TIME ZONE 'Africa/Accra';

        BEGIN
            INSERT INTO akoma.booking (member_id, session_id, booked_at, booked_by_staff_id, legacy_booking_id)
            VALUES (v_member, v_session, v_start, v_sys, r.booking_id::integer)
            RETURNING booking_id INTO v_id;

            INSERT INTO legacy.booking_import_result (legacy_booking_id, outcome, booking_id)
            VALUES (r.booking_id::integer, 'inserted', v_id);
        EXCEPTION WHEN OTHERS THEN
            GET STACKED DIAGNOSTICS v_state = RETURNED_SQLSTATE, v_msg = MESSAGE_TEXT;
            INSERT INTO legacy.booking_import_result (legacy_booking_id, outcome, sqlstate, message)
            VALUES (r.booking_id::integer, 'refused', v_state, v_msg);
            RAISE NOTICE 'CSV booking % REFUSED by the database: [%] %', r.booking_id, v_state, v_msg;
        END;
    END LOOP;
END
$$;
