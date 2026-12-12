-- =====================================================================
-- Phase 9 · Activity 4 · Historical data and audit
-- db/tests/system/04_history_audit.sql             (akoma_verify only)
--
-- Proves the database can RECONSTRUCT the past and say WHO changed WHAT and
-- WHEN. Expected outcomes come from MODEL.md §8 (history strategy),
-- REQUIREMENTS.md (FR-03..FR-05, FR-13..FR-17, NFR-06/07/09/10/11),
-- the ambiguity decisions (AMB-05, 13, 33, 35, 38) and IMPLEMENTATION_NOTES
-- §4.3/§5 (system identity, actor rules). Dates are relative to today
-- (d = current_date) because the rules forbid back-dating by normal staff.
-- Fixtures labelled "P9H ..." are committed into the throw-away akoma_verify.
-- Status REVIEW = behaviour recorded; the expected outcome is a design
-- decision the approved documents do not settle.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir _harness.sql
-- data/plan_changes.csv for HIS-02i (the legacy copy no longer holds e-mails, issue 9); run from the repository root
CREATE TEMP TABLE csv_plan_changes (member_email text, old_plan text, new_plan text, changed_on text, changed_by text);
\copy csv_plan_changes FROM 'data/plan_changes.csv' WITH (FORMAT csv, HEADER true)

-- ---------------------------------------------------------------------
-- Fixtures
-- ---------------------------------------------------------------------
DO $$
DECLARE v bigint;
BEGIN
    PERFORM akoma.set_actor_staff((SELECT staff_id FROM akoma.staff WHERE role = 'system'));
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9H Manager', 'manager') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('mgr', v);
    PERFORM akoma.set_actor_staff(v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9H Desk', 'front_desk')        RETURNING staff_id INTO v; PERFORM pg_temp.set_id('desk', v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9H Former Desk', 'front_desk') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('gone', v);
    UPDATE akoma.staff SET is_active = false WHERE staff_id = v;
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9H Trainer', 'general')        RETURNING staff_id INTO v; PERFORM pg_temp.set_id('tr', v);
    INSERT INTO akoma.trainer (trainer_id) VALUES (v);
    INSERT INTO akoma.class_type (name) VALUES ('P9H Type') RETURNING class_type_id INTO v; PERFORM pg_temp.set_id('type', v);
    INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('P9H_PLAN', 'P9H plan', 'per month') RETURNING plan_id INTO v; PERFORM pg_temp.set_id('plan', v);
    PERFORM pg_temp.set_id('payg',    (SELECT plan_id FROM akoma.membership_plan WHERE plan_code = 'PAY_AS_YOU_GO'));
    PERFORM pg_temp.set_id('monthly', (SELECT plan_id FROM akoma.membership_plan WHERE plan_code = 'MONTHLY'));
    PERFORM pg_temp.set_id('pack',    (SELECT plan_id FROM akoma.membership_plan WHERE plan_code = 'CLASS_PACK'));
    FOR i IN 1..3 LOOP
        INSERT INTO akoma.member (full_name, email) VALUES ('P9H Member ' || i, 'p9h.m' || i || '@verify.test') RETURNING member_id INTO v;
        PERFORM pg_temp.set_id('m' || i, v);
    END LOOP;
    FOR i IN 1..3 LOOP
        INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
        VALUES (pg_temp.id('type'), pg_temp.id('tr'), now() + make_interval(days => 6 + i), now() + make_interval(days => 6 + i, hours => 1), 10, 'in_person', pg_temp.id('mgr'), pg_temp.room())
        RETURNING session_id INTO v;
        PERFORM pg_temp.set_id('s' || i, v);
    END LOOP;
END $$;

-- Plan on a date: the same half-open rule as Q4/Q5 (MODEL §8.2)
CREATE OR REPLACE FUNCTION pg_temp.plan_on(p_member bigint, p_date date) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT coalesce(string_agg(p.plan_code, '+' ORDER BY p.plan_code), 'none')
      FROM akoma.membership_period mp JOIN akoma.membership_plan p USING (plan_id)
     WHERE mp.member_id = p_member AND daterange(mp.start_date, mp.end_date, '[)') @> p_date $$;
-- Price on a date: latest effective_from on or before the date (MODEL §8.4)
CREATE OR REPLACE FUNCTION pg_temp.price_on(p_plan bigint, p_date date) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT coalesce((SELECT amount_ghs::text FROM akoma.plan_price
                      WHERE plan_id = p_plan AND effective_from <= p_date
                      ORDER BY effective_from DESC LIMIT 1), 'none') $$;
-- Audit trail of one row, as text: action/actor/changed fields
CREATE OR REPLACE FUNCTION pg_temp.trail(p_entity text, p_id bigint) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT coalesce(string_agg(a.action || ' by ' || coalesce(s.full_name, 'member ' || a.changed_by_member_id), ' -> ' ORDER BY a.audit_id), 'no audit rows')
      FROM akoma.audit_log a LEFT JOIN akoma.staff s ON s.staff_id = a.changed_by_staff_id
     WHERE a.entity_name = p_entity AND a.record_id = p_id $$;

-- =====================================================================
-- HIS-01..03  Membership history (VR-21..VR-23, FR-03, FR-04, PLN-01..04, NFR-07)
-- Member 1: PAY_AS_YOU_GO from d-60 -> MONTHLY from d-10 -> CLASS_PACK from d
-- =====================================================================
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    PERFORM pg_temp.t_ok('HIS-01a', 'VR-21, FR-03', 'Member signs up: PAY_AS_YOU_GO from d-60',
        format('INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (%s, %s, current_date - 60, %s)',
               pg_temp.id('m1'), pg_temp.id('payg'), pg_temp.id('mgr')), true);
    PERFORM pg_temp.t_ok('HIS-01b', 'VR-21, PLN-02', 'Plan change d-10 in ONE transaction: close old period, open MONTHLY on the same date',
        format('UPDATE akoma.membership_period SET end_date = current_date - 10 WHERE member_id = %1$s AND end_date IS NULL;
                INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (%1$s, %2$s, current_date - 10, %3$s)',
               pg_temp.id('m1'), pg_temp.id('monthly'), pg_temp.id('mgr')), true);
END $$;
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_ok('HIS-01c', 'VR-21, PLN-02', 'Second plan change today by FRONT DESK: MONTHLY -> CLASS_PACK',
        format('UPDATE akoma.membership_period SET end_date = current_date WHERE member_id = %1$s AND end_date IS NULL;
                INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (%1$s, %2$s, current_date, %3$s)',
               pg_temp.id('m1'), pg_temp.id('pack'), pg_temp.id('desk')), true);
    PERFORM pg_temp.t_eq('HIS-01d', 'VR-21, NFR-06', 'All three periods kept, none overwritten (plan [start, end) recorded by)',
        (SELECT string_agg(p.plan_code || ' [' || (mp.start_date - current_date) || ', ' || coalesce((mp.end_date - current_date)::text, 'open') || ') ' || s.full_name, ' | ' ORDER BY mp.start_date)
           FROM akoma.membership_period mp JOIN akoma.membership_plan p USING (plan_id) JOIN akoma.staff s ON s.staff_id = mp.recorded_by_staff_id
          WHERE mp.member_id = pg_temp.id('m1')),
        'PAY_AS_YOU_GO [-60, -10) P9H Manager | MONTHLY [-10, 0) P9H Manager | CLASS_PACK [0, open) P9H Desk');
END $$;

DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT * FROM (VALUES ('HIS-02a', -61, 'none', 'day before sign-up'),
                                   ('HIS-02b', -60, 'PAY_AS_YOU_GO', 'sign-up day'),
                                   ('HIS-02c', -11, 'PAY_AS_YOU_GO', 'day before 1st change'),
                                   ('HIS-02d', -10, 'MONTHLY', '1st change day (new plan applies, AMB-05)'),
                                   ('HIS-02e',  -1, 'MONTHLY', 'yesterday'),
                                   ('HIS-02f',   0, 'CLASS_PACK', 'today = 2nd change day'),
                                   ('HIS-02g', 365, 'CLASS_PACK', 'a year ahead (open period)')) t(id, off, plan, what)
    LOOP
        PERFORM pg_temp.t_eq(r.id, 'VR-22, FR-04, BR-03', 'Plan on d' || CASE WHEN r.off >= 0 THEN '+' ELSE '' END || r.off || ' (' || r.what || ')',
                             pg_temp.plan_on(pg_temp.id('m1'), current_date + r.off), r.plan);
    END LOOP;
END $$;

DO $$ BEGIN
    -- whole seeded history: exactly one plan per member per day, no gaps, from first known plan to the reference date
    PERFORM pg_temp.t_eq('HIS-02h', 'VR-22, NFR-07', 'Seed: member-days 2025-01-20..2025-02-28 with zero or several plans (12 members x 40 days)',
        (SELECT count(*)::text FROM akoma.member m CROSS JOIN generate_series(date '2025-01-20', date '2025-02-28', '1 day') g(day)
          WHERE m.email NOT LIKE 'p9h.%' AND m.status = 'active'
            AND (SELECT count(*) FROM akoma.membership_period mp
                  WHERE mp.member_id = m.member_id AND daterange(mp.start_date, mp.end_date, '[)') @> g.day::date) <> 1), '0');
    PERFORM pg_temp.t_eq('HIS-02i', 'VR-22, DC-04', 'Seed history matches every row of plan_changes.csv (old plan ends and new plan starts on changed_on)',
        (SELECT count(*)::text FROM csv_plan_changes c   -- data/plan_changes.csv: legacy no longer holds e-mails (issue 9)
           JOIN akoma.member m ON m.email = lower(btrim(c.member_email))
          WHERE EXISTS (SELECT 1 FROM akoma.membership_period o JOIN akoma.membership_plan op USING (plan_id)
                         WHERE o.member_id = m.member_id AND op.plan_code = btrim(c.old_plan) AND o.end_date = c.changed_on::date)
            AND EXISTS (SELECT 1 FROM akoma.membership_period n JOIN akoma.membership_plan np USING (plan_id)
                         WHERE n.member_id = m.member_id AND np.plan_code = btrim(c.new_plan) AND n.start_date = c.changed_on::date))
        || ' of ' || (SELECT count(*) FROM csv_plan_changes), '3 of 3');
END $$;

DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_err('HIS-03a', 'VR-23, BR-10', 'New plan opened WITHOUT closing the current one (two plans from d+5)',
        format('INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (%s, %s, current_date + 5, %s)',
               pg_temp.id('m1'), pg_temp.id('monthly'), pg_temp.id('desk')), '23P01', 'ex_membership_period_no_overlap');
    PERFORM pg_temp.t_err('HIS-03b', 'VR-23, AMB-35', 'Back-dated period before the start of the current one (d-5)',
        format('INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id) VALUES (%s, %s, current_date - 5, current_date - 4, %s)',
               pg_temp.id('m1'), pg_temp.id('monthly'), pg_temp.id('desk')), 'AK006');
    PERFORM pg_temp.t_err('HIS-03c', 'VR-23, PLN-04', 'Rewriting which plan a past period was on',
        format('UPDATE akoma.membership_period SET plan_id = %s WHERE member_id = %s AND start_date = current_date - 60',
               pg_temp.id('monthly'), pg_temp.id('m1')), 'AK006');
    PERFORM pg_temp.t_err('HIS-03d', 'VR-23, PLN-04', 'Moving the start of a past period',
        format('UPDATE akoma.membership_period SET start_date = current_date - 59 WHERE member_id = %s AND start_date = current_date - 60', pg_temp.id('m1')), 'AK006');
    PERFORM pg_temp.t_err('HIS-03e', 'VR-23, AMB-33', 'FRONT DESK correcting an end date that is already set',
        format('UPDATE akoma.membership_period SET end_date = current_date - 11 WHERE member_id = %s AND start_date = current_date - 60', pg_temp.id('m1')), 'AK006');
    PERFORM pg_temp.t_err('HIS-03f', 'VR-23, BKG-08', 'Deleting a past period',
        format('DELETE FROM akoma.membership_period WHERE member_id = %s AND start_date = current_date - 60', pg_temp.id('m1')), 'AK009');
END $$;
-- Member 3 left: one closed period [d-30, d-20); a manager corrects its end to d-21 (AMB-33)
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
    VALUES (pg_temp.id('m3'), pg_temp.id('monthly'), current_date - 30, current_date - 20, pg_temp.id('mgr'));
END $$;
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    PERFORM pg_temp.t_ok('HIS-03g', 'VR-23, AMB-33', 'MANAGER corrects an end date already set (d-20 -> d-21)',
        format('UPDATE akoma.membership_period SET end_date = current_date - 21 WHERE member_id = %s', pg_temp.id('m3')), true);
    PERFORM pg_temp.t_eq('HIS-03h', 'VR-29, AMB-33', 'The correction is audited: old end, new end, by whom',
        (SELECT (a.old_values ->> 'end_date') || ' -> ' || (a.new_values ->> 'end_date') || ' by ' || s.full_name
           FROM akoma.audit_log a JOIN akoma.staff s ON s.staff_id = a.changed_by_staff_id
          WHERE a.entity_name = 'membership_period' AND a.action = 'update'
            AND a.record_id = (SELECT period_id FROM akoma.membership_period WHERE member_id = pg_temp.id('m3'))
          ORDER BY a.audit_id DESC LIMIT 1),
        (current_date - 20)::text || ' -> ' || (current_date - 21)::text || ' by P9H Manager');
    PERFORM pg_temp.t_eq('HIS-03i', 'VR-22, PLN-10', 'A member who left has NO plan after the end date (gap allowed only after leaving)',
        pg_temp.plan_on(pg_temp.id('m3'), current_date - 21) || ' / ' || pg_temp.plan_on(pg_temp.id('m3'), current_date - 22), 'none / MONTHLY');
END $$;

-- =====================================================================
-- HIS-04..05  Booking history (VR-24, VR-25, FR-13, FR-14, BR-02, BKG-01..06)
-- Member 1: desk books s1; member books s2 online; desk cancels s1; desk rebooks s1
-- =====================================================================
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_ok('HIS-04a', 'VR-24', 'Front desk books member 1 into s1',
        format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)', pg_temp.id('m1'), pg_temp.id('s1'), pg_temp.id('desk')), true);
END $$;
DO $$ BEGIN
    PERFORM akoma.set_actor_member(pg_temp.id('m1'));
    PERFORM pg_temp.t_ok('HIS-04b', 'VR-24, AMB-30', 'Member 1 books s2 online (acting as themself)',
        format('INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id) VALUES (%s, %s, %s)', pg_temp.id('m1'), pg_temp.id('s2'), pg_temp.id('m1')), true);
END $$;
SELECT pg_sleep(1.1) \gset
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_ok('HIS-04c', 'VR-24, FR-14', 'Front desk cancels the s1 booking (a second later)',
        format($f$UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = %s
                  WHERE member_id = %s AND session_id = %s AND status = 'booked'$f$, pg_temp.id('desk'), pg_temp.id('m1'), pg_temp.id('s1')), true);
    PERFORM pg_temp.t_ok('HIS-04d', 'VR-24', 'Front desk books member 1 into s1 AGAIN (new booking, not a revival)',
        format('INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)', pg_temp.id('m1'), pg_temp.id('s1'), pg_temp.id('desk')), true);
    PERFORM pg_temp.set_id('b_cancelled', (SELECT booking_id FROM akoma.booking WHERE member_id = pg_temp.id('m1') AND session_id = pg_temp.id('s1') AND status = 'cancelled'));
    PERFORM pg_temp.set_id('b_online',    (SELECT booking_id FROM akoma.booking WHERE member_id = pg_temp.id('m1') AND session_id = pg_temp.id('s2')));
END $$;
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    PERFORM pg_temp.t_eq('HIS-04e', 'VR-25, FR-13', 'Member 1 complete booking history, oldest first (session status [plan at booking])',
        (SELECT string_agg(CASE b.session_id WHEN pg_temp.id('s1') THEN 's1' WHEN pg_temp.id('s2') THEN 's2' END || ' ' || b.status
                           || ' [' || pg_temp.plan_on(b.member_id, (b.booked_at AT TIME ZONE 'Africa/Accra')::date) || ']', ' | ' ORDER BY b.booked_at, b.booking_id)
           FROM akoma.booking b WHERE b.member_id = pg_temp.id('m1')),
        's1 cancelled [CLASS_PACK] | s2 booked [CLASS_PACK] | s1 booked [CLASS_PACK]');
    PERFORM pg_temp.t_eq('HIS-04f', 'VR-24, BKG-07', 'Cancelled booking keeps its original facts and adds the cancellation (who / when)',
        (SELECT format('booked_by=%s cancelled_by=%s booked_at<cancelled_at=%s', bs.full_name, cs.full_name, (b.booked_at < b.cancelled_at)::text)
           FROM akoma.booking b JOIN akoma.staff bs ON bs.staff_id = b.booked_by_staff_id JOIN akoma.staff cs ON cs.staff_id = b.cancelled_by_staff_id
          WHERE b.booking_id = pg_temp.id('b_cancelled')),
        'booked_by=P9H Desk cancelled_by=P9H Desk booked_at<cancelled_at=true');
    PERFORM pg_temp.t_err('HIS-04g', 'VR-24, BKG-06', 'Rewriting when a booking was made',
        format('UPDATE akoma.booking SET booked_at = booked_at - interval ''1 day'' WHERE booking_id = %s', pg_temp.id('b_online')), 'AK003');
    PERFORM pg_temp.t_err('HIS-04h', 'VR-24, BKG-06', 'Re-attributing a booking to another member',
        format('UPDATE akoma.booking SET member_id = %s, booked_by_member_id = NULL, booked_by_staff_id = %s WHERE booking_id = %s',
               pg_temp.id('m2'), pg_temp.id('desk'), pg_temp.id('b_online')), 'AK003');
    PERFORM pg_temp.t_err('HIS-04i', 'VR-24', 'Rewriting the time of a cancellation afterwards',
        format('UPDATE akoma.booking SET cancelled_at = cancelled_at + interval ''1 hour'' WHERE booking_id = %s', pg_temp.id('b_cancelled')), 'AK003');
    PERFORM pg_temp.t_err('HIS-04j', 'VR-24, BKG-01', 'Deleting a cancelled booking',
        format('DELETE FROM akoma.booking WHERE booking_id = %s', pg_temp.id('b_cancelled')), 'AK009');

    -- seed: nothing lost in migration
    PERFORM pg_temp.t_eq('HIS-05a', 'VR-25, BR-02', 'Every CSV booking 1..95 is either in akoma.booking or recorded as refused (with reason)',
        (SELECT count(*) FILTER (WHERE b.booking_id IS NOT NULL) || ' migrated + '
             || count(*) FILTER (WHERE r.outcome = 'refused' AND r.sqlstate IS NOT NULL) || ' refused + '
             || count(*) FILTER (WHERE b.booking_id IS NULL AND r.outcome IS DISTINCT FROM 'refused') || ' missing'
           FROM (SELECT DISTINCT booking_id::int AS id FROM legacy.class_bookings) c
           LEFT JOIN akoma.booking b ON b.legacy_booking_id = c.id
           LEFT JOIN legacy.booking_import_result r ON r.legacy_booking_id = c.id),
        '93 migrated + 2 refused + 0 missing');
    PERFORM pg_temp.t_eq('HIS-05b', 'VR-25, FR-22', 'Seed: Kwame Owusu''s history = 10 bookings, plan at booking 4 x PAY_AS_YOU_GO + 6 x MONTHLY',
        (SELECT count(*) || ' bookings: ' || string_agg(DISTINCT pc || ' x' || n, ', ')
           FROM (SELECT pg_temp.plan_on(b.member_id, (b.booked_at AT TIME ZONE 'Africa/Accra')::date) AS pc,
                        count(*) OVER (PARTITION BY pg_temp.plan_on(b.member_id, (b.booked_at AT TIME ZONE 'Africa/Accra')::date)) AS n
                   FROM akoma.booking b JOIN akoma.member m USING (member_id) WHERE m.email = 'kwame.o@example.com') x),
        '10 bookings: MONTHLY x6, PAY_AS_YOU_GO x4');
END $$;

-- =====================================================================
-- HIS-06  Price history (VR-26, FR-05, PLN-07, PLN-12, AMB-38)
-- P9H_PLAN: 100.00 from d, 120.00 from d+10, 150.00 from d+20
-- =====================================================================
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    PERFORM pg_temp.t_ok('HIS-06a', 'VR-26, FR-05', 'Three prices recorded as three rows (today, d+10, d+20)',
        format('INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (%1$s, 100.00, current_date, %2$s), (%1$s, 120.00, current_date + 10, %2$s), (%1$s, 150.00, current_date + 20, %2$s)',
               pg_temp.id('plan'), pg_temp.id('mgr')), true);
END $$;
DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT * FROM (VALUES ('HIS-06b', -1, 'none'), ('HIS-06c', 0, '100.00'), ('HIS-06d', 9, '100.00'), ('HIS-06e', 10, '120.00'),
                                   ('HIS-06f', 19, '120.00'), ('HIS-06g', 20, '150.00'), ('HIS-06h', 400, '150.00')) t(id, off, price)
    LOOP
        PERFORM pg_temp.t_eq(r.id, 'VR-26, BR-11', 'Price of P9H_PLAN on d' || CASE WHEN r.off >= 0 THEN '+' ELSE '' END || r.off,
                             pg_temp.price_on(pg_temp.id('plan'), current_date + r.off), r.price);
    END LOOP;
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    PERFORM pg_temp.t_err('HIS-06i', 'VR-26, PLN-07', 'Editing a recorded price (would silently change the past)',
        format('UPDATE akoma.plan_price SET amount_ghs = 99.00 WHERE plan_id = %s AND effective_from = current_date', pg_temp.id('plan')), 'AK007');
    PERFORM pg_temp.t_err('HIS-06j', 'VR-26, AMB-38', 'Back-dating a new price to yesterday',
        format('INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (%s, 110.00, current_date - 1, %s)', pg_temp.id('plan'), pg_temp.id('mgr')), 'AK007');
    PERFORM pg_temp.t_err('HIS-06k', 'VR-26', 'Deleting a recorded price',
        format('DELETE FROM akoma.plan_price WHERE plan_id = %s AND effective_from = current_date + 20', pg_temp.id('plan')), 'AK009');
    PERFORM pg_temp.t_eq('HIS-06l', 'VR-26, FR-02', 'Seed: price on 2025-02-01 for each plan = plans.csv',
        (SELECT string_agg(p.plan_code || ' ' || pg_temp.price_on(p.plan_id, date '2025-02-01'), ', ' ORDER BY p.plan_code)
           FROM akoma.membership_plan p WHERE p.plan_code IN ('MONTHLY', 'CLASS_PACK', 'PAY_AS_YOU_GO')),
        'CLASS_PACK 180.00, MONTHLY 200.00, PAY_AS_YOU_GO 25.00');
    PERFORM pg_temp.t_eq('HIS-06m', 'VR-26, BKG-07', 'Dispute support: plan and plan price in force when each of Kwame''s bookings was made',
        (SELECT string_agg(DISTINCT x, ', ') FROM (
            SELECT pg_temp.plan_on(b.member_id, d) || ' @ ' || pg_temp.price_on((SELECT plan_id FROM akoma.membership_plan WHERE plan_code = pg_temp.plan_on(b.member_id, d)), d) AS x
              FROM akoma.booking b JOIN akoma.member m USING (member_id), LATERAL (SELECT (b.booked_at AT TIME ZONE 'Africa/Accra')::date AS d) dd
             WHERE m.email = 'kwame.o@example.com') y),
        'MONTHLY @ 200.00, PAY_AS_YOU_GO @ 25.00');
END $$;

-- =====================================================================
-- HIS-07..10  Audit: who changed what, and when (VR-27..VR-30)
-- =====================================================================
DO $$ BEGIN
    PERFORM pg_temp.t_eq('HIS-07a', 'VR-27, FR-15', 'Audit trail of the cancelled booking (staff booked, staff cancelled)',
        pg_temp.trail('booking', pg_temp.id('b_cancelled')), 'insert by P9H Desk -> update by P9H Desk');
    PERFORM pg_temp.t_eq('HIS-07b', 'VR-27, FR-15', 'The update row records the status change booked -> cancelled',
        (SELECT (old_values ->> 'status') || ' -> ' || (new_values ->> 'status') FROM akoma.audit_log
          WHERE entity_name = 'booking' AND record_id = pg_temp.id('b_cancelled') AND action = 'update'), 'booked -> cancelled');
    PERFORM pg_temp.t_eq('HIS-07c', 'VR-27, FR-15', '"When" in the audit = cancellation time on the booking',
        (SELECT (a.changed_at = b.cancelled_at)::text FROM akoma.audit_log a JOIN akoma.booking b ON b.booking_id = a.record_id
          WHERE a.entity_name = 'booking' AND a.record_id = pg_temp.id('b_cancelled') AND a.action = 'update'), 'true');
    PERFORM pg_temp.t_eq('HIS-07d', 'VR-27, AMB-30', 'Online booking audited as done by the MEMBER, not by staff',
        pg_temp.trail('booking', pg_temp.id('b_online')), 'insert by member ' || pg_temp.id('m1'));
    PERFORM pg_temp.t_eq('HIS-08a', 'VR-28, FR-16', 'Each new price audited once, by who recorded it',
        (SELECT count(*) || ' x insert by ' || string_agg(DISTINCT s.full_name, ',') FROM akoma.audit_log a JOIN akoma.staff s ON s.staff_id = a.changed_by_staff_id
          WHERE a.entity_name = 'plan_price' AND a.record_id IN (SELECT plan_price_id FROM akoma.plan_price WHERE plan_id = pg_temp.id('plan'))),
        '3 x insert by P9H Manager');
    PERFORM pg_temp.t_eq('HIS-09a', 'VR-29, FR-17', 'Member 1 plan history audited: 3 periods opened, 2 closed, each with its actor',
        (SELECT string_agg(a.action || ' by ' || s.full_name, ' -> ' ORDER BY a.audit_id) FROM akoma.audit_log a JOIN akoma.staff s ON s.staff_id = a.changed_by_staff_id
          WHERE a.entity_name = 'membership_period' AND a.record_id IN (SELECT period_id FROM akoma.membership_period WHERE member_id = pg_temp.id('m1'))),
        'insert by P9H Manager -> update by P9H Manager -> insert by P9H Manager -> update by P9H Desk -> insert by P9H Desk');
END $$;
-- Session changes that matter in disputes (AMB-40: audit only): reschedule, capacity, cancellation
DO $$ BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    UPDATE akoma.class_session SET starts_at = starts_at + interval '1 hour', ends_at = ends_at + interval '1 hour', capacity = 12
     WHERE session_id = pg_temp.id('s3');
    UPDATE akoma.class_session SET status = 'cancelled', cancelled_at = now(), cancelled_by_staff_id = pg_temp.id('mgr')
     WHERE session_id = pg_temp.id('s3');
END $$;
DO $$ BEGIN
    PERFORM pg_temp.t_eq('HIS-09b', 'VR-27, AMB-40', 'Rescheduled session: audit keeps the OLD start time and capacity',
        (SELECT ((new_values ->> 'starts_at')::timestamptz - (old_values ->> 'starts_at')::timestamptz)::text || ', capacity ' || (old_values ->> 'capacity') || ' -> ' || (new_values ->> 'capacity')
           FROM akoma.audit_log WHERE entity_name = 'class_session' AND record_id = pg_temp.id('s3') AND action = 'update' ORDER BY audit_id LIMIT 1),
        '01:00:00, capacity 10 -> 12');
    PERFORM pg_temp.t_eq('HIS-09c', 'VR-27, SCH-05', 'Session trail: created, rescheduled, cancelled - each by the manager',
        pg_temp.trail('class_session', pg_temp.id('s3')), 'insert by P9H Manager -> update by P9H Manager -> update by P9H Manager');
END $$;
-- No-op update: nothing changed, so nothing to audit
DO $$
DECLARE v_before bigint; v_after bigint;
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    SELECT count(*) INTO v_before FROM akoma.audit_log;
    UPDATE akoma.class_type SET name = name WHERE class_type_id = pg_temp.id('type');
    SELECT count(*) INTO v_after FROM akoma.audit_log;
    PERFORM pg_temp.t_eq('HIS-09d', 'VR-27', 'An UPDATE that changes nothing writes no audit row (no noise)', (v_after - v_before)::text, '0');
END $$;

-- ---- Privacy in the audit log (IMP-02, NOTE-04) ----
DO $$ DECLARE v bigint; BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id)
    VALUES (pg_temp.id('m2'), 'health', 'P9H SECRET knee injury', pg_temp.id('mgr')) RETURNING note_id INTO v;
    PERFORM pg_temp.set_id('m2note', v);
    -- since issue 11 (2026-12-12) anonymising also deletes the note, so its id is kept here
    UPDATE akoma.member SET full_name = 'Anonymised member', email = NULL, phone = NULL, status = 'anonymised' WHERE member_id = pg_temp.id('m2');
END $$;
DO $$ BEGIN
    PERFORM pg_temp.t_eq('HIS-10a', 'VR-32, NOTE-04, AMB-26', 'Note audited (who/when) without its content: written, then erased with the anonymisation',
        (SELECT string_agg(action, ' + ' ORDER BY audit_id) || ', content copied: ' || bool_or(coalesce(old_values::text, '') || coalesce(new_values::text, '') LIKE '%SECRET%')
           FROM akoma.audit_log WHERE entity_name = 'member_note' AND record_id = pg_temp.id('m2note')),
        'insert + delete, content copied: false');
    PERFORM pg_temp.t_eq('HIS-10b', 'VR-27, AMB-26', 'Anonymisation audited with personal_details_changed, but the old email is in NO audit row',
        (SELECT (SELECT (new_values ->> 'personal_details_changed') FROM akoma.audit_log
                  WHERE entity_name = 'member' AND record_id = pg_temp.id('m2') AND action = 'update' ORDER BY audit_id DESC LIMIT 1)
                || ' / rows containing the email: ' || count(*)
           FROM akoma.audit_log WHERE coalesce(old_values::text, '') || coalesce(new_values::text, '') LIKE '%p9h.m2@verify.test%'),
        'true / rows containing the email: 0');
END $$;

-- ---- An actor is required; the audit log is append-only (NFR-10, AUD-08) ----
DO $$ BEGIN
    -- no set_actor_* in this transaction
    PERFORM pg_temp.t_err('HIS-10c', 'VR-30, AUD-08', 'Closing a plan period with no actor set in the transaction',
        format('UPDATE akoma.membership_period SET end_date = current_date + 30 WHERE member_id = %s AND end_date IS NULL', pg_temp.id('m1')), 'AK008');
    PERFORM pg_temp.t_err('HIS-10d', 'VR-30, AUD-08', 'Rescheduling a session with no actor set',
        format('UPDATE akoma.class_session SET starts_at = starts_at + interval ''1 hour'', ends_at = ends_at + interval ''1 hour'' WHERE session_id = %s', pg_temp.id('s1')), 'AK008');
    PERFORM pg_temp.t_err('HIS-10e', 'VR-30, AUD-08', 'Acting as an INACTIVE staff member',
        format('SELECT akoma.set_actor_staff(%s)', pg_temp.id('gone')), 'AK008');
    PERFORM pg_temp.t_err('HIS-10f', 'VR-30, NFR-10', 'Editing an audit row',     'UPDATE akoma.audit_log SET changed_at = now() WHERE audit_id = (SELECT max(audit_id) FROM akoma.audit_log)', 'AK009');
    PERFORM pg_temp.t_err('HIS-10g', 'VR-30, NFR-10', 'Deleting an audit row',    'DELETE FROM akoma.audit_log WHERE audit_id = (SELECT max(audit_id) FROM akoma.audit_log)', 'AK009');
    PERFORM pg_temp.t_err('HIS-10h', 'VR-30, NFR-10', 'Truncating the audit log', 'TRUNCATE akoma.audit_log', 'AK009');
END $$;

-- ---- The application role (least privilege, as the Java layer connects) ----
DO $$ BEGIN
    PERFORM pg_temp.t_err('HIS-10i', 'VR-30, NFR-10', 'App role writing its own audit row',
        $q$SET LOCAL ROLE akoma_app_role; INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id, new_values) VALUES ('staff', 1, 'insert', 1, '{}')$q$, '42501');
    PERFORM pg_temp.t_err('HIS-10j', 'VR-26', 'App role editing a price', 'SET LOCAL ROLE akoma_app_role; UPDATE akoma.plan_price SET amount_ghs = 1 WHERE false', '42501');
    PERFORM pg_temp.t_err('HIS-10k', 'VR-24', 'App role deleting a booking', 'SET LOCAL ROLE akoma_app_role; DELETE FROM akoma.booking WHERE false', '42501');
    -- D-03: the app cannot create or change staff, so it cannot invent an
    -- "owner" to act as. Staff administration is an admin task.
    PERFORM pg_temp.t_err('HIS-10t', 'VR-30, D-03', 'App role creating a staff member (e.g. a fake owner)',
        $q$SET LOCAL ROLE akoma_app_role; INSERT INTO akoma.staff (full_name, role) VALUES ('Fake Owner', 'owner')$q$, '42501');
    PERFORM pg_temp.t_err('HIS-10u', 'VR-30, D-03', 'App role promoting a staff member',
        $q$SET LOCAL ROLE akoma_app_role; UPDATE akoma.staff SET role = 'owner' WHERE false$q$, '42501');
    PERFORM pg_temp.t_err('HIS-10v', 'VR-30, D-03', 'App role re-activating a trainer',
        $q$SET LOCAL ROLE akoma_app_role; UPDATE akoma.trainer SET is_active = true WHERE false$q$, '42501');
    PERFORM pg_temp.t_err('HIS-10l', 'VR-30, IMP §5.1', 'App role acting as the system "Legacy import" identity',
        format('SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(%s)', (SELECT staff_id FROM akoma.staff WHERE role = 'system')), 'AK008');
    PERFORM pg_temp.t_err('HIS-10m', 'VR-30, NFR-11, IMP §4.3', 'App role attributing a NEW future booking to the system "Legacy import" identity (only the migration role may write as it)',
        format('SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(%s); INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (%s, %s, current_date, %s); INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)',
               pg_temp.id('desk'), pg_temp.id('m3'), pg_temp.id('monthly'), pg_temp.id('desk'), pg_temp.id('m3'), pg_temp.id('s2'), (SELECT staff_id FROM akoma.staff WHERE role = 'system')), '*');
    -- control for HIS-10m: the SAME statement naming the front desk is accepted, so a refusal above is about the system identity.
    -- m3 has left, so both statements first record a new plan for m3 (PLN-09: a plan is needed to book,
    -- AK012); the refusal in HIS-10m is then about the system identity only. Both are undone.
    PERFORM pg_temp.t_ok('HIS-10m2', 'VR-30', 'Control for HIS-10m: same booking by the app role, attributed to the real front-desk user',
        format('SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(%s); INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id) VALUES (%s, %s, current_date, %s); INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (%s, %s, %s)',
               pg_temp.id('desk'), pg_temp.id('m3'), pg_temp.id('monthly'), pg_temp.id('desk'), pg_temp.id('m3'), pg_temp.id('s2'), pg_temp.id('desk')), false);
END $$;

-- ---- Whose name goes in the audit? The row's "by" column wins over the session actor ----
-- Each probe runs in a savepoint that is undone; its outcome is captured in
-- variables first and recorded AFTER the undo (so the result row survives).
DO $$
DECLARE v_out text; v_status text;
BEGIN
    -- (a) no actor set at all, but the row names a staff member
    BEGIN
        INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan'), 160.00, current_date + 30, pg_temp.id('mgr'));
        v_out := 'ACCEPTED - audit names: ' || pg_temp.trail('plan_price', (SELECT max(plan_price_id) FROM akoma.plan_price));
        RAISE EXCEPTION USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
              WHEN OTHERS THEN v_out := 'refused [' || SQLSTATE || '] ' || SQLERRM;
    END;
    -- Activity 9: owner decision 2026-12-11 (OBS-15 option "refuse system + inactive"): the row
    -- fact stays the actor by design, so HIS-10n / HIS-10o now have an expected result.
    PERFORM pg_temp.rec('HIS-10n', 'VR-30, AUD-08', 'No actor set in the transaction; the row''s recorded_by names the manager',
                        'accepted, audit names the manager (decided: actor = row fact, else session actor)', v_out,
                        CASE WHEN v_out LIKE 'ACCEPTED - audit names: insert by P9H Manager%' THEN 'PASS' ELSE 'FAIL' END);

    -- (b) actor = front desk, row claims the manager
    BEGIN
        PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
        INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id) VALUES (pg_temp.id('plan'), 160.00, current_date + 30, pg_temp.id('mgr'));
        v_out := 'ACCEPTED - audit names: ' || pg_temp.trail('plan_price', (SELECT max(plan_price_id) FROM akoma.plan_price))
              || '; audit rows naming the real actor (desk): '
              || (SELECT count(*) FROM akoma.audit_log a WHERE a.changed_by_staff_id = pg_temp.id('desk') AND a.entity_name = 'plan_price'
                                                      AND a.record_id = (SELECT max(plan_price_id) FROM akoma.plan_price));
        RAISE EXCEPTION USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
              WHEN OTHERS THEN v_out := 'refused [' || SQLSTATE || '] ' || SQLERRM;
    END;
    PERFORM pg_temp.rec('HIS-10o', 'VR-28, NFR-11', 'Logged-in actor = FRONT DESK, but the row says recorded_by = MANAGER',
                        'accepted, audit names the manager (decided: a mismatch between two ACTIVE real staff is allowed)', v_out,
                        CASE WHEN v_out LIKE 'ACCEPTED - audit names: insert by P9H Manager%' THEN 'PASS' ELSE 'FAIL' END);

    -- (c) the row names an INACTIVE staff member (set_actor_staff refuses them, HIS-10e)
    BEGIN
        PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
        INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m3'), pg_temp.id('s1'), pg_temp.id('gone'));
        v_out := 'ACCEPTED - audit names: ' || pg_temp.trail('booking', (SELECT max(booking_id) FROM akoma.booking));
        v_status := 'REVIEW';
        RAISE EXCEPTION USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
              WHEN OTHERS THEN v_out := 'refused [' || SQLSTATE || '] ' || SQLERRM; v_status := 'PASS';
    END;
    PERFORM pg_temp.rec('HIS-10p', 'VR-30, NFR-11', 'Booking attributed to an INACTIVE (former) staff member',
                        'consistent with HIS-10e (refused)?', v_out, v_status);
END $$;

-- ---- Completeness: every business row has its "created" audit entry ----
DO $$ BEGIN
    PERFORM pg_temp.t_eq('HIS-10q', 'VR-27..VR-29, NFR-09', 'Rows in member/booking/session/period/price/note WITHOUT an insert audit row (seed + all tests)',
        (SELECT (
            (SELECT count(*) FROM akoma.member x            WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'member'            AND a.record_id = x.member_id      AND a.action = 'insert')) +
            (SELECT count(*) FROM akoma.booking x           WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'booking'           AND a.record_id = x.booking_id     AND a.action = 'insert')) +
            (SELECT count(*) FROM akoma.class_session x     WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'class_session'     AND a.record_id = x.session_id     AND a.action = 'insert')) +
            (SELECT count(*) FROM akoma.membership_period x WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'membership_period' AND a.record_id = x.period_id      AND a.action = 'insert')) +
            (SELECT count(*) FROM akoma.plan_price x        WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'plan_price'        AND a.record_id = x.plan_price_id  AND a.action = 'insert')) +
            (SELECT count(*) FROM akoma_private.member_note x WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'member_note'     AND a.record_id = x.note_id        AND a.action = 'insert'))
         )::text), '0');
END $$;

\ir _report.sql
