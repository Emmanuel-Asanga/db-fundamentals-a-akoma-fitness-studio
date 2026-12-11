-- =====================================================================
-- 99_seed_checks.sql - runs INSIDE the seed transaction, before COMMIT.
-- Every check that fails raises an exception: psql stops, the transaction
-- is rolled back, nothing is kept. Expected values come from MODEL.md
-- sec. 14 (hand-checked against the raw CSV in Phase 5).
-- =====================================================================
DO $$
DECLARE
    fx       integer := CASE WHEN EXISTS (SELECT 1 FROM akoma.member WHERE email = 'never.booked@fixture.test') THEN 1 ELSE 0 END;
    n        bigint;
    v_text   text;
    v_bad    text;

BEGIN
    -- C1 staging = the files, unchanged row counts
    IF (SELECT count(*) FROM legacy.class_bookings) <> 95
    OR (SELECT count(*) FROM legacy.plans) <> 3
    OR (SELECT count(*) FROM legacy.plan_changes) <> 3 THEN
        RAISE EXCEPTION 'FAIL C1: staging row counts differ from the CSV files';
    END IF;
    RAISE NOTICE 'PASS C1: staging holds 95 bookings, 3 plans, 3 plan changes (raw, as text)';

    -- C2 the flat file is internally consistent where we rely on it
    SELECT string_agg(e, ', ') INTO v_bad FROM (
        SELECT lower(btrim(member_email)) e FROM legacy.class_bookings
        GROUP BY 1 HAVING count(DISTINCT (btrim(member_name), btrim(member_phone), btrim(current_plan), coalesce(btrim(member_notes), ''))) > 1) x;
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'FAIL C2a: conflicting member details for %', v_bad; END IF;
    SELECT string_agg(k, ', ') INTO v_bad FROM (
        SELECT class_name || ' ' || class_datetime k FROM legacy.class_bookings
        GROUP BY class_name, class_datetime HAVING count(DISTINCT (trainer, class_capacity)) > 1) x;
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'FAIL C2b: conflicting session details for %', v_bad; END IF;
    RAISE NOTICE 'PASS C2: one name/phone/plan/note per member e-mail; one trainer/capacity per session';

    -- C3 row counts in the new schema
    IF (SELECT count(*) FROM akoma.member)            <> 11 + fx
    OR (SELECT count(*) FROM akoma.staff)             <> 6          -- system, Esi, Owner, 3 trainers
    OR (SELECT count(*) FROM akoma.trainer)           <> 3
    OR (SELECT count(*) FROM akoma.class_type)        <> 5 + fx
    OR (SELECT count(*) FROM akoma.membership_plan)   <> 3
    OR (SELECT count(*) FROM akoma.plan_price)        <> 3
    OR (SELECT count(*) FROM akoma.membership_period) <> 14 + fx    -- 11 first + 3 changes
    OR (SELECT count(*) FROM akoma.class_session)     <> 20 + fx
    OR (SELECT count(*) FROM akoma_private.member_note) <> 6 THEN
        RAISE EXCEPTION 'FAIL C3: unexpected row counts';
    END IF;
    RAISE NOTICE 'PASS C3: 11 members, 6 staff, 3 trainers, 5 class types, 3 plans, 3 prices, 14 periods, 20 sessions, 6 notes (+% fixture rows each where applicable)', fx;

    -- C4 every CSV booking accounted for: 93 inserted, exactly 94 and 95 refused
    IF (SELECT count(*) FROM legacy.booking_import_result) <> 95 THEN
        RAISE EXCEPTION 'FAIL C4a: not every CSV booking has an outcome';
    END IF;
    SELECT string_agg(legacy_booking_id || ':' || sqlstate, ', ' ORDER BY legacy_booking_id) INTO v_text
    FROM legacy.booking_import_result WHERE outcome = 'refused';
    IF v_text IS DISTINCT FROM '94:AK001, 95:23505' THEN
        RAISE EXCEPTION 'FAIL C4b: refused bookings were % (expected 94:AK001, 95:23505)', v_text;
    END IF;
    IF (SELECT count(*) FROM akoma.booking) <> 93 THEN RAISE EXCEPTION 'FAIL C4c'; END IF;
    RAISE NOTICE 'PASS C4: 95 offered, 93 inserted, refused = % (94 session full, 95 duplicate)', v_text;

    -- C5 no session over capacity; the two problem sessions
    IF EXISTS (SELECT 1 FROM akoma.class_session cs
               WHERE (SELECT count(*) FROM akoma.booking b WHERE b.session_id = cs.session_id AND b.status = 'booked') > cs.capacity) THEN
        RAISE EXCEPTION 'FAIL C5a: a session is over capacity';
    END IF;
    SELECT string_agg(ct.name || ' ' || to_char(cs.starts_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI') || ' = '
                      || (SELECT count(*) FROM akoma.booking b WHERE b.session_id = cs.session_id AND b.status = 'booked') || '/' || cs.capacity,
                      '; ' ORDER BY cs.starts_at) INTO v_text
    FROM akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id)
    WHERE (ct.name, cs.starts_at) IN (('Strength', TIMESTAMP '2025-02-07 12:00' AT TIME ZONE 'Africa/Accra'),
                                      ('Pilates',  TIMESTAMP '2025-02-04 12:00' AT TIME ZONE 'Africa/Accra'));
    IF v_text IS DISTINCT FROM 'Pilates 2025-02-04 12:00 = 5/8; Strength 2025-02-07 12:00 = 8/8' THEN
        RAISE EXCEPTION 'FAIL C5b: %', v_text;
    END IF;
    RAISE NOTICE 'PASS C5: no session over capacity; %', v_text;

    -- C6 February bookings per trainer (BQ2 expectation)
    SELECT string_agg(full_name || ' ' || n_b, ', ' ORDER BY n_b DESC) INTO v_text FROM (
        SELECT s.full_name, count(*) n_b
        FROM akoma.booking b JOIN akoma.class_session cs USING (session_id) JOIN akoma.staff s ON s.staff_id = cs.trainer_id
        WHERE b.status = 'booked'
          AND cs.starts_at >= TIMESTAMP '2025-02-01' AT TIME ZONE 'Africa/Accra'
          AND cs.starts_at <  TIMESTAMP '2025-03-01' AT TIME ZONE 'Africa/Accra'
        GROUP BY s.full_name) x;
    IF v_text IS DISTINCT FROM 'Comfort A. 44, Daniel K. 27, Priscilla O. 20' THEN RAISE EXCEPTION 'FAIL C6: %', v_text; END IF;
    RAISE NOTICE 'PASS C6: February bookings by trainer: %', v_text;

    -- C7 Kwame: 10 bookings, plan on the booking date (BQ4 expectation)
    SELECT string_agg(b.legacy_booking_id || '=' || p.plan_code, ', ' ORDER BY b.booked_at) INTO v_text
    FROM akoma.booking b
    JOIN akoma.member m ON m.member_id = b.member_id AND m.email = 'kwame.o@example.com'
    LEFT JOIN akoma.membership_period mp ON mp.member_id = m.member_id
         AND daterange(mp.start_date, mp.end_date, '[)') @> (b.booked_at AT TIME ZONE 'Africa/Accra')::date
    LEFT JOIN akoma.membership_plan p ON p.plan_id = mp.plan_id;
    IF v_text IS DISTINCT FROM '2=PAY_AS_YOU_GO, 6=PAY_AS_YOU_GO, 12=PAY_AS_YOU_GO, 87=PAY_AS_YOU_GO, 26=MONTHLY, 40=MONTHLY, 48=MONTHLY, 51=MONTHLY, 69=MONTHLY, 74=MONTHLY' THEN
        RAISE EXCEPTION 'FAIL C7: %', v_text;
    END IF;
    RAISE NOTICE 'PASS C7: Kwame (CSV id=plan at booking): %', v_text;

    -- C8 Yaa's plan on given dates (BQ5 expectation)
    SELECT string_agg(d::text || '=' || coalesce(p.plan_code, 'none'), ', ' ORDER BY d) INTO v_text
    FROM unnest(ARRAY[DATE '2025-02-01', DATE '2025-02-13', DATE '2025-02-14']) d
    JOIN akoma.member m ON m.email = 'yaa.b@example.com'
    LEFT JOIN akoma.membership_period mp ON mp.member_id = m.member_id AND daterange(mp.start_date, mp.end_date, '[)') @> d
    LEFT JOIN akoma.membership_plan p ON p.plan_id = mp.plan_id;
    IF v_text IS DISTINCT FROM '2025-02-01=MONTHLY, 2025-02-13=MONTHLY, 2025-02-14=CLASS_PACK' THEN RAISE EXCEPTION 'FAIL C8: %', v_text; END IF;
    RAISE NOTICE 'PASS C8: Yaa %', v_text;

    -- C9 derived current plan = current_plan in the export, for every member
    SELECT string_agg(m.email, ', ') INTO v_bad
    FROM akoma.member m
    JOIN (SELECT DISTINCT lower(btrim(member_email)) e, btrim(current_plan) cp FROM legacy.class_bookings) l ON l.e = m.email
    LEFT JOIN akoma.membership_period mp ON mp.member_id = m.member_id AND mp.end_date IS NULL
    LEFT JOIN akoma.membership_plan p ON p.plan_id = mp.plan_id
    WHERE p.plan_code IS DISTINCT FROM l.cp;
    IF v_bad IS NOT NULL THEN RAISE EXCEPTION 'FAIL C9: current plan mismatch for %', v_bad; END IF;
    RAISE NOTICE 'PASS C9: every member''s open period matches current_plan in the export';

    -- C10 notes
    SELECT string_agg(category || ' ' || c, ', ' ORDER BY category) INTO v_text
    FROM (SELECT category, count(*) c FROM akoma_private.member_note GROUP BY category) x;
    IF v_text IS DISTINCT FROM 'goal 1, health 4, preference 1' THEN RAISE EXCEPTION 'FAIL C10: %', v_text; END IF;
    RAISE NOTICE 'PASS C10: notes %', v_text;

    -- C11 legacy attribution and audit
    IF EXISTS (SELECT 1 FROM akoma.booking b JOIN akoma.class_session cs USING (session_id)
               WHERE b.booked_at <> cs.starts_at
                  OR b.booked_by_staff_id <> (SELECT staff_id FROM akoma.staff WHERE role = 'system')
                  OR b.legacy_booking_id IS NULL) THEN
        RAISE EXCEPTION 'FAIL C11a: a migrated booking is not attributed to the legacy import at session start';
    END IF;
    n := (SELECT count(*) FROM akoma.audit_log WHERE entity_name = 'booking' AND changed_at = now());
    IF n <> 93 THEN RAISE EXCEPTION 'FAIL C11b: % booking audit rows (expected 93: refused attempts leave none)', n; END IF;
    IF EXISTS (SELECT 1 FROM akoma.audit_log WHERE entity_name = 'membership_period' AND action = 'update' AND changed_at = now()
               AND changed_by_staff_id NOT IN (SELECT staff_id FROM akoma.staff WHERE full_name IN ('Esi (front desk)', 'Owner (name not recorded)'))) THEN
        RAISE EXCEPTION 'FAIL C11c: plan change not attributed to the staff named in the CSV';
    END IF;
    RAISE NOTICE 'PASS C11: bookings attributed to Legacy import at session start; 93 booking audit rows (none for refused attempts); plan changes audited as Esi / Owner';
END
$$;

-- Evidence tables
\echo ''
\echo '--- Refused CSV bookings (kept as investigation evidence) ---'
SELECT r.legacy_booking_id, c.member_email, c.class_name, c.class_datetime, r.sqlstate, r.message
FROM   legacy.booking_import_result r JOIN legacy.class_bookings c ON c.booking_id::integer = r.legacy_booking_id
WHERE  r.outcome = 'refused' ORDER BY 1;

\echo '--- Sessions: booked / capacity ---'
SELECT cs.session_id, ct.name AS class, to_char(cs.starts_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI') AS starts,
       s.full_name AS trainer,
       count(b.booking_id) FILTER (WHERE b.status = 'booked') AS booked, cs.capacity
FROM   akoma.class_session cs
JOIN   akoma.class_type ct USING (class_type_id)
JOIN   akoma.staff s ON s.staff_id = cs.trainer_id
LEFT   JOIN akoma.booking b ON b.session_id = cs.session_id
GROUP  BY cs.session_id, ct.name, cs.starts_at, s.full_name, cs.capacity
ORDER  BY cs.starts_at;

\echo '--- Plan history (members with a change) ---'
SELECT m.full_name, p.plan_code, mp.start_date, mp.end_date, st.full_name AS recorded_by
FROM   akoma.membership_period mp
JOIN   akoma.member m USING (member_id)
JOIN   akoma.membership_plan p USING (plan_id)
JOIN   akoma.staff st ON st.staff_id = mp.recorded_by_staff_id
WHERE  m.member_id IN (SELECT member_id FROM akoma.membership_period GROUP BY member_id HAVING count(*) > 1)
ORDER  BY m.full_name, mp.start_date;

\echo '--- Audit rows written by this seed ---'
SELECT entity_name, action, count(*) FROM akoma.audit_log WHERE changed_at = now() GROUP BY 1, 2 ORDER BY 1, 2;
