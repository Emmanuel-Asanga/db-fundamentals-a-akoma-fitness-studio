-- =====================================================================
-- verify/03_race_result.sql - READ-ONLY. After the two-connection race:
-- the capacity-1 session holds exactly one active booking (member A).
-- =====================================================================
\set ON_ERROR_STOP 1
BEGIN READ ONLY;
DO $$
DECLARE v_active integer; v_who text;
BEGIN
    SELECT count(*) FILTER (WHERE b.status = 'booked'), string_agg(m.email, ',') FILTER (WHERE b.status = 'booked')
    INTO v_active, v_who
    FROM akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id)
    LEFT JOIN akoma.booking b ON b.session_id = cs.session_id
    LEFT JOIN akoma.member m ON m.member_id = b.member_id
    WHERE ct.name = 'CONCURRENCY TEST class';
    IF v_active = 1 AND v_who = 'member.a@concurrency.test' THEN
        RAISE NOTICE 'PASS RACE: capacity-1 session has exactly 1 active booking (member A); member B was refused';
    ELSE
        RAISE EXCEPTION 'FAIL RACE: % active bookings (%)', v_active, v_who;
    END IF;
END
$$;
ROLLBACK;
