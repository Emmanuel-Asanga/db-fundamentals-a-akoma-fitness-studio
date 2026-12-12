-- =====================================================================
-- Phase 9 · Activity 5 · edge-case data for the five business queries
-- db/tests/system/05_queries_edge_setup.sql        (akoma_verify only)
--
-- COMMITS extra rows into the throw-away akoma_verify AFTER the base
-- captures have been taken. Unlike sql/tests/business_queries_edge_cases.sql
-- (Phase 7), NOTHING here switches triggers off (OBS-12): past rows go in
-- through the same audited legacy-import path the seed uses (system actor,
-- admin connection), so every constraint and trigger stays active.
-- All times are studio time (Africa/Accra). Sessions last 60 minutes.
--
--  E1 2025-01-28 23:59 A  q3_old                     (just BEFORE the 30-day window)
--  E2 2025-01-29 00:00 B  q3_edge                    (first instant of the window)
--  E3 2025-01-31 23:59 B  p_a3                       (in window, NOT February)
--  E4 2025-02-01 00:00 A  -                          (first instant of February, zero bookings)
--  E5 2025-02-11 10:00 B  Kwame, booked 2025-02-09 23:30 (booked BEFORE his plan change, class AFTER it)
--  E6 2025-02-15 10:00 A  p_a1, p_a2                 (session then CANCELLED BY THE STUDIO)
--  E7 2025-02-16 10:00 A  p_a1, p_a2 + q3_cancel     (q3_cancel's booking CANCELLED)
--  E8 2025-02-28 23:59 A  p_feb28                    (last minute of February)
--  E9 2025-03-01 00:00 B  p_feb28                    (first instant after February)
--  E10 2025-03-05 10:00 A q3_future, booked 2025-02-20 (only booking is for a FUTURE class)
--  Members with no booking: q3_never (active), q3_anon (anonymised)
--  Trainer Z: no sessions at all.
-- =====================================================================
\set ON_ERROR_STOP 1
DO $$ BEGIN
    IF current_database() <> 'akoma_verify' THEN RAISE EXCEPTION 'Refusing to run in database "%"', current_database(); END IF;
END $$;

BEGIN;
DO $$
DECLARE
    v_sys bigint := (SELECT staff_id FROM akoma.staff WHERE role = 'system');
    v_a bigint; v_b bigint; v_z bigint; v_type bigint; v bigint;
    s record;
BEGIN
    PERFORM akoma.set_actor_staff(v_sys);
    CREATE TEMP TABLE e_id (k text PRIMARY KEY, id bigint) ON COMMIT DROP;

    INSERT INTO akoma.staff (full_name, role) VALUES ('P9Q Trainer A', 'general') RETURNING staff_id INTO v_a;
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9Q Trainer B', 'general') RETURNING staff_id INTO v_b;
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9Q Trainer Zero', 'general') RETURNING staff_id INTO v_z;
    INSERT INTO akoma.trainer (trainer_id) VALUES (v_a), (v_b), (v_z);
    INSERT INTO akoma.class_type (name) VALUES ('P9Q Edge Class') RETURNING class_type_id INTO v_type;

    FOR s IN SELECT * FROM (VALUES
        ('E1', '2025-01-28 23:59', 'A'), ('E2', '2025-01-29 00:00', 'B'), ('E3', '2025-01-31 23:59', 'B'),
        ('E4', '2025-02-01 00:00', 'A'), ('E5', '2025-02-11 10:00', 'B'), ('E6', '2025-02-15 10:00', 'A'),
        ('E7', '2025-02-16 10:00', 'A'), ('E8', '2025-02-28 23:59', 'A'), ('E9', '2025-03-01 00:00', 'B'),
        ('E10', '2025-03-05 10:00', 'A')) t(k, at, tr)
    LOOP
        INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
        VALUES (v_type, CASE s.tr WHEN 'A' THEN v_a ELSE v_b END,
                s.at::timestamp AT TIME ZONE 'Africa/Accra', (s.at::timestamp + interval '1 hour') AT TIME ZONE 'Africa/Accra',
                4, 'in_person', v_sys)
        RETURNING session_id INTO v;
        INSERT INTO e_id VALUES (s.k, v);
    END LOOP;

    FOR s IN SELECT unnest(ARRAY['q3_old','q3_edge','q3_cancel','q3_never','q3_anon','q3_future','q3_late','p_feb28','p_a1','p_a2','p_a3']) AS k LOOP
        INSERT INTO akoma.member (full_name, email) VALUES ('P9Q ' || s.k, 'p9q.' || replace(s.k, '_', '.') || '@verify.test') RETURNING member_id INTO v;
        INSERT INTO e_id VALUES (s.k, v);
    END LOOP;
    INSERT INTO e_id VALUES ('kwame', (SELECT member_id FROM akoma.member WHERE email = 'kwame.o@example.com'));

    -- bookings: (member, session, booked_at in studio time; NULL = two days before the class)
    FOR s IN SELECT * FROM (VALUES
        ('q3_old', 'E1', NULL), ('q3_edge', 'E2', NULL), ('p_a3', 'E3', NULL),
        ('kwame', 'E5', '2025-02-09 23:30'),
        ('p_a1', 'E6', NULL), ('p_a2', 'E6', NULL),
        ('p_a1', 'E7', NULL), ('p_a2', 'E7', NULL), ('q3_cancel', 'E7', NULL),
        ('p_feb28', 'E8', NULL), ('p_feb28', 'E9', NULL),
        ('q3_future', 'E10', '2025-02-20 10:00'),
        -- Activity 9 (DEF-03): booked AFTER the reference date -> as of 28 Feb this member had never booked
        ('q3_late', 'E10', '2025-03-02 09:00')) t(m, sess, at)
    LOOP
        INSERT INTO akoma.booking (member_id, session_id, booked_at, booked_by_staff_id)
        VALUES ((SELECT id FROM e_id WHERE k = s.m), (SELECT id FROM e_id WHERE k = s.sess),
                coalesce(s.at::timestamp AT TIME ZONE 'Africa/Accra',
                         (SELECT starts_at - interval '2 days' FROM akoma.class_session WHERE session_id = (SELECT id FROM e_id WHERE k = s.sess))),
                v_sys);
    END LOOP;

    -- q3_cancel cancels E7 the day before the class (after booking, before start: both rules hold)
    UPDATE akoma.booking SET status = 'cancelled', cancelled_at = TIMESTAMP '2025-02-15 09:00' AT TIME ZONE 'Africa/Accra', cancelled_by_staff_id = v_sys
     WHERE member_id = (SELECT id FROM e_id WHERE k = 'q3_cancel') AND session_id = (SELECT id FROM e_id WHERE k = 'E7');
    -- the studio cancels E6; its two bookings are left unchanged (AMB-28)
    UPDATE akoma.class_session SET status = 'cancelled', cancelled_at = TIMESTAMP '2025-02-14 12:00' AT TIME ZONE 'Africa/Accra', cancelled_by_staff_id = v_sys
     WHERE session_id = (SELECT id FROM e_id WHERE k = 'E6');
    -- q3_anon is anonymised (AMB-26)
    UPDATE akoma.member SET full_name = 'Anonymised member', email = NULL, phone = NULL, status = 'anonymised'
     WHERE member_id = (SELECT id FROM e_id WHERE k = 'q3_anon');
END $$;
COMMIT;

SELECT ct.name, to_char(cs.starts_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI') AS starts, s.full_name AS trainer, cs.status,
       count(b.booking_id) FILTER (WHERE b.status = 'booked') AS booked, count(b.booking_id) FILTER (WHERE b.status = 'cancelled') AS cancelled
FROM akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id) JOIN akoma.staff s ON s.staff_id = cs.trainer_id
LEFT JOIN akoma.booking b ON b.session_id = cs.session_id
WHERE ct.name = 'P9Q Edge Class'
GROUP BY ct.name, cs.starts_at, s.full_name, cs.status ORDER BY cs.starts_at;
