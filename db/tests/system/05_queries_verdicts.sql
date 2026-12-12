-- =====================================================================
-- Phase 9 · Activity 5 · verdicts on the five official business queries
-- db/tests/system/05_queries_verdicts.sql          (akoma_verify only)
--
-- The runner extracted the 5 statements from sql/business_queries.sql (the
-- delivered file, unchanged) and captured every result as a table
-- p9q.q<n>_<run>, keeping row order in column rn. Runs:
--   base           seed data, defaults (Kwame; Yaa on 2025-02-01), studio time zone
--   tzE / tzW      same, session TimeZone Pacific/Kiritimati (UTC+14) / Pacific/Pago_Pago (UTC-11)
--   yaa13 yaa14 kw09 kw10 pre nomem upper   Q4/Q5 parameter variations
--   edge edgeE edgeW   after 05_queries_edge_setup.sql, in the three zones
--
-- ORACLE: base results are compared with answers derived independently from
-- the raw CSV files (text, never touched by the model) - not with the
-- queries' own tables. Since evaluation issue 9 (2026-12-12) the CSV files
-- are read here, from data/, into temporary tables, because the legacy copy
-- in the database no longer holds member e-mails. Run from the repository
-- root (as every runner does): \copy paths are relative to it. Edge expectations are worked
-- out by hand from the edge data listed in 05_queries_edge_setup.sql.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir _harness.sql

-- The raw CSV files, as loaded by db/seed/01_legacy_staging.sql (all text)
CREATE TEMP TABLE csv_class_bookings (
    booking_id text, member_name text, member_email text, member_phone text, current_plan text,
    class_name text, trainer text, class_capacity text, class_datetime text, member_notes text);
CREATE TEMP TABLE csv_plan_changes (member_email text, old_plan text, new_plan text, changed_on text, changed_by text);
\copy csv_class_bookings FROM 'data/class_bookings.csv' WITH (FORMAT csv, HEADER true)
\copy csv_plan_changes   FROM 'data/plan_changes.csv'   WITH (FORMAT csv, HEADER true)

-- Helper: rows in a but not in b, and in b but not in a (columns given as SQL text)
CREATE OR REPLACE FUNCTION pg_temp.diff(p_a text, p_b text, p_cols text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v_ab int; v_ba int;
BEGIN
    EXECUTE format('SELECT count(*) FROM (SELECT %3$s FROM %1$s EXCEPT ALL SELECT %3$s FROM %2$s) x', p_a, p_b, p_cols) INTO v_ab;
    EXECUTE format('SELECT count(*) FROM (SELECT %3$s FROM %2$s EXCEPT ALL SELECT %3$s FROM %1$s) x', p_a, p_b, p_cols) INTO v_ba;
    RETURN v_ab || ' missing / ' || v_ba || ' extra';
END $$;
CREATE OR REPLACE FUNCTION pg_temp.n(p_table text) RETURNS text LANGUAGE plpgsql AS $$
DECLARE v int; BEGIN EXECUTE 'SELECT count(*) FROM ' || p_table INTO v; RETURN v::text; END $$;

-- ---------------------------------------------------------------------
-- Independent oracle from the raw CSV files (data/*.csv, loaded above)
-- ---------------------------------------------------------------------
CREATE TEMP VIEW o_csv AS             -- CSV bookings that the business accepted (94 over capacity, 95 duplicate: AMB-03, AMB-04)
    SELECT booking_id::int AS id, lower(btrim(member_email)) AS email, btrim(class_name) AS class_name, btrim(trainer) AS trainer,
           class_capacity::int AS capacity, class_datetime AS starts
      FROM csv_class_bookings WHERE booking_id::int NOT IN (94, 95);
CREATE TEMP VIEW o_q1 AS
    SELECT class_name, starts AS starts_at_accra, count(*)::bigint AS booked, max(capacity) AS capacity FROM o_csv
     WHERE starts >= '2025-02-01' AND starts < '2025-03-01' GROUP BY class_name, starts
    UNION ALL SELECT 'TEST FIXTURE - empty session', '2025-02-28 18:00', 0, 10;     -- labelled seed fixture (AMB-09; name and capacity from db/seed/90_test_fixtures.sql)
CREATE TEMP VIEW o_q2 AS
    SELECT trainer, count(*)::bigint AS february_bookings FROM o_csv
     WHERE starts >= '2025-02-01' AND starts < '2025-03-01' GROUP BY trainer;
CREATE TEMP VIEW o_q3 AS               -- members (by e-mail) with no accepted CSV booking for a class in [2025-01-29, 2025-03-01)
    SELECT DISTINCT email FROM o_csv c
     WHERE NOT EXISTS (SELECT 1 FROM o_csv r WHERE r.email = c.email AND r.starts >= '2025-01-29' AND r.starts < '2025-03-01')
    UNION SELECT m.email FROM akoma.member m          -- active members who never appear in the CSV (the labelled fixture member)
     WHERE m.status = 'active' AND m.email NOT LIKE 'p9q.%' AND m.email NOT IN (SELECT email FROM o_csv);
CREATE TEMP VIEW o_plan AS             -- plan on a date from plan_changes.csv: before changed_on -> old plan, from it -> new plan
    SELECT lower(btrim(member_email)) AS email, btrim(old_plan) AS old_plan, btrim(new_plan) AS new_plan, changed_on::date AS changed_on
      FROM csv_plan_changes;
CREATE TEMP VIEW o_q4 AS               -- Kwame's accepted CSV bookings with the plan from the change log (migrated booked_at = class time, AMB-06)
    SELECT c.id AS csv_booking_id, CASE WHEN c.starts::date < p.changed_on THEN p.old_plan ELSE p.new_plan END AS plan_when_booked
      FROM o_csv c JOIN o_plan p ON p.email = c.email WHERE c.email = 'kwame.o@example.com';

DO $$
DECLARE v text; v_reason text;
BEGIN
    -- ================= capture completeness =================
    PERFORM pg_temp.t_eq('BQ-00', 'VR-34..VR-38', 'Result tables captured (13 runs x 5 queries) from the delivered sql/business_queries.sql',
        (SELECT count(*)::text FROM information_schema.tables WHERE table_schema = 'p9q' AND table_name ~ '^q[1-5]_'), '65');

    -- ================= Q1 =================
    PERFORM pg_temp.t_eq('BQ-01a', 'VR-34, FR-19', 'Q1: one row per February session (20 incl. the unbooked fixture), no duplicates',
        (SELECT count(*) || ' rows / ' || count(DISTINCT session_id) || ' sessions' FROM p9q.q1_base), '20 rows / 20 sessions');
    PERFORM pg_temp.t_eq('BQ-01b', 'VR-34, RR-04', 'Q1 = independent answer from the raw CSV (class, start, booked, capacity)',
        pg_temp.diff('p9q.q1_base', 'o_q1', 'class_name, starts_at_accra, booked, capacity'), '0 missing / 0 extra');
    PERFORM pg_temp.t_eq('BQ-01c', 'VR-34', 'Q1 percentage and spaces consistent with booked / capacity on every row',
        (SELECT count(*)::text FROM p9q.q1_base WHERE occupancy_pct <> round(100.0 * booked / capacity, 1) OR spaces_remaining <> capacity - booked) || ' bad rows', '0 bad rows');
    PERFORM pg_temp.t_eq('BQ-01d', 'VR-34, DQ-03', 'Q1 key rows: Strength 02-07 12:00 / Pilates 02-04 12:00 / empty fixture',
        (SELECT string_agg(booked || '/' || capacity || ' ' || occupancy_pct, ' | ' ORDER BY starts_at_accra) FROM p9q.q1_base
          WHERE (class_name, starts_at_accra) IN (('Strength', '2025-02-07 12:00'), ('Pilates', '2025-02-04 12:00'), ('TEST FIXTURE - empty session', '2025-02-28 18:00'))),
        '5/8 62.5 | 8/8 100.0 | 0/10 0.0');
    PERFORM pg_temp.t_eq('BQ-01e', 'VR-34', 'Q1 no duplicate counting: sum(booked) = booked bookings on February sessions in the database',
        (SELECT sum(booked)::text FROM p9q.q1_base) || ' / ' ||
        (SELECT count(*) FROM akoma.booking b JOIN akoma.class_session s USING (session_id)
          WHERE b.status = 'booked' AND s.starts_at >= '2025-02-01 00:00+00' AND s.starts_at < '2025-03-01 00:00+00'
            AND s.class_type_id <> (SELECT class_type_id FROM akoma.class_type WHERE name = 'P9Q Edge Class')), '91 / 91');
    PERFORM pg_temp.t_eq('BQ-01f', 'VR-34', 'Q1 rows in start-time order', (SELECT count(*)::text FROM (SELECT starts_at_accra < lag(starts_at_accra) OVER (ORDER BY rn) AS bad FROM p9q.q1_base) x WHERE bad) || ' out of order', '0 out of order');
    -- edge
    PERFORM pg_temp.t_eq('BQ-01g', 'VR-34', 'Q1 edge: 25 rows = 20 + 5 new February sessions', pg_temp.n('p9q.q1_edge'), '25');
    PERFORM pg_temp.t_eq('BQ-01h', 'VR-34', 'Q1 edge: date boundaries - which P9Q sessions are listed',
        (SELECT string_agg(starts_at_accra, ', ' ORDER BY starts_at_accra) FROM p9q.q1_edge WHERE class_name = 'P9Q Edge Class'),
        '2025-02-01 00:00, 2025-02-11 10:00, 2025-02-15 10:00, 2025-02-16 10:00, 2025-02-28 23:59');
    PERFORM pg_temp.t_eq('BQ-01i', 'VR-34, VR-16', 'Q1 edge: booked/capacity pct status of the P9Q sessions (zero-booking, cancelled booking, studio-cancelled)',
        (SELECT string_agg(substr(starts_at_accra, 6) || ' ' || booked || '/' || capacity || ' ' || occupancy_pct || ' ' || session_status, ' | ' ORDER BY starts_at_accra)
           FROM p9q.q1_edge WHERE class_name = 'P9Q Edge Class'),
        '02-01 00:00 0/4 0.0 scheduled | 02-11 10:00 1/4 25.0 scheduled | 02-15 10:00 2/4 50.0 cancelled | 02-16 10:00 2/4 50.0 scheduled | 02-28 23:59 1/4 25.0 scheduled');
    PERFORM pg_temp.t_eq('BQ-01j', 'VR-34', 'Q1 edge: the 20 original rows are unchanged',
        pg_temp.diff('(SELECT * FROM p9q.q1_base) b', '(SELECT * FROM p9q.q1_edge WHERE class_name <> ''P9Q Edge Class'') e',
                     'session_id, class_name, trainer, starts_at_accra, session_status, booked, capacity, occupancy_pct'), '0 missing / 0 extra');

    -- ================= Q2 =================
    PERFORM pg_temp.t_eq('BQ-02a', 'VR-35, FR-20', 'Q2 = independent answer from the raw CSV (trainer, February bookings)',
        pg_temp.diff('p9q.q2_base', 'o_q2', 'trainer, february_bookings'), '0 missing / 0 extra');
    PERFORM pg_temp.t_eq('BQ-02b', 'VR-35', 'Q2 ranking', (SELECT string_agg(trainer || ' ' || february_bookings || ' #' || booking_rank, ', ' ORDER BY rn) FROM p9q.q2_base),
        'Comfort A. 44 #1, Daniel K. 27 #2, Priscilla O. 20 #3');
    PERFORM pg_temp.t_eq('BQ-02c', 'VR-35', 'Q2 total = Q1 total (no booking counted twice or lost)',
        (SELECT sum(february_bookings)::text FROM p9q.q2_base) || ' = ' || (SELECT sum(booked)::text FROM p9q.q1_base), '91 = 91');
    -- AMB-48 (2026-12-12): bookings on a class the STUDIO cancelled no longer count for its trainer.
    -- Trainer A: E7 2 + E8 1 = 3 (was 5 with the 2 bookings on the studio-cancelled E6).
    PERFORM pg_temp.t_eq('BQ-02d', 'VR-35, AMB-48', 'Q2 edge: zero-trainers listed at 0; ties share a rank; studio-cancelled E6 not credited',
        (SELECT string_agg(trainer || ' ' || february_bookings || ' #' || booking_rank, ', ' ORDER BY rn) FROM p9q.q2_edge),
        'Comfort A. 44 #1, Daniel K. 27 #2, Priscilla O. 20 #3, P9Q Trainer A 3 #4, P9Q Trainer B 1 #5, P9Q Trainer Zero 0 #6');

    -- ================= Q3 =================
    PERFORM pg_temp.t_eq('BQ-03a', 'VR-36, FR-21', 'Q3 = independent answer from the raw CSV (+ active members never in the CSV)',
        pg_temp.diff('p9q.q3_base', 'o_q3', 'email'), '0 missing / 0 extra');
    PERFORM pg_temp.t_eq('BQ-03b', 'VR-36, RR-03', 'Q3 base rows (reason, last class)',
        (SELECT string_agg(full_name || ': ' || reason || coalesce(' ' || last_booked_class, ''), ' | ' ORDER BY rn) FROM p9q.q3_base),
        'TEST FIXTURE - member who never booked: never booked | Abena Osei: no booking in window 2025-01-20 07:00 | Kojo Anane: no booking in window 2025-01-20 07:00');
    PERFORM pg_temp.t_eq('BQ-03c', 'VR-36', 'Q3 edge: last class 2025-01-28 23:59 (one minute before the window) -> listed',
        (SELECT reason || ' ' || last_booked_class FROM p9q.q3_edge WHERE email = 'p9q.q3.old@verify.test'), 'no booking in window 2025-01-28 23:59');
    PERFORM pg_temp.t_eq('BQ-03d', 'VR-36', 'Q3 edge: class at 2025-01-29 00:00 (first instant of the window) -> NOT listed',
        (SELECT count(*)::text FROM p9q.q3_edge WHERE email = 'p9q.q3.edge@verify.test'), '0');
    PERFORM pg_temp.t_eq('BQ-03e', 'VR-36, VR-16', 'Q3 edge: only booking in the window was cancelled -> listed, labelled correctly',
        (SELECT reason FROM p9q.q3_edge WHERE email = 'p9q.q3.cancel@verify.test'), 'only cancelled bookings');
    PERFORM pg_temp.t_eq('BQ-03f', 'VR-36, RR-03', 'Q3 edge: active member who never booked -> listed',
        (SELECT reason FROM p9q.q3_edge WHERE email = 'p9q.q3.never@verify.test'), 'never booked');
    PERFORM pg_temp.t_eq('BQ-03g', 'VR-36, AMB-26', 'Q3 edge: anonymised member is not a retention target -> NOT listed',
        (SELECT count(*)::text FROM p9q.q3_edge WHERE full_name = 'Anonymised member' OR email IS NULL), '0');
    PERFORM pg_temp.t_eq('BQ-03h', 'VR-36', 'Q3 edge: members with a class on 31 Jan 23:59 or 28 Feb 23:59 -> NOT listed',
        (SELECT count(*)::text FROM p9q.q3_edge WHERE email IN ('p9q.p.a3@verify.test', 'p9q.p.feb28@verify.test')), '0');
    PERFORM pg_temp.t_eq('BQ-03i', 'VR-36', 'Q3 edge: exactly the expected members added to the base list',
        (SELECT string_agg(email, ', ' ORDER BY email) FROM p9q.q3_edge WHERE email LIKE 'p9q.%' AND email NOT IN ('p9q.q3.future@verify.test', 'p9q.q3.late@verify.test')),
        'p9q.q3.cancel@verify.test, p9q.q3.never@verify.test, p9q.q3.old@verify.test');
    -- the member whose only booking is for a FUTURE class (2025-03-05, booked 2025-02-20)
    SELECT reason INTO v_reason FROM p9q.q3_edge WHERE email = 'p9q.q3.future@verify.test';
    IF v_reason = 'only cancelled bookings' THEN
        PERFORM pg_temp.rec('BQ-03j', 'VR-36, RR-03', 'Q3 edge: member with an ACTIVE booking for a future class (5 Mar) - reason label must match the data',
                            'a reason that is true (the booking is not cancelled)', 'listed with reason "only cancelled bookings" - but the booking is active', 'FAIL');
    ELSE
        PERFORM pg_temp.rec('BQ-03j', 'VR-36, RR-03', 'Q3 edge: member with an ACTIVE booking for a future class (5 Mar) - reason label must match the data',
                            'a reason that is true', coalesce('listed: ' || v_reason, 'not listed'), 'PASS');
    END IF;
    -- Activity 9 (DEF-03): the "never booked" label is as of the reference date
    PERFORM pg_temp.t_eq('BQ-03l', 'VR-36, RR-03', 'Q3 edge: member whose only booking was made AFTER the reference date (2 Mar, for 5 Mar) -> listed as "never booked" (as of 28 Feb)',
        (SELECT coalesce(max(reason), 'not listed') FROM p9q.q3_edge WHERE email = 'p9q.q3.late@verify.test'), 'never booked');
    -- Activity 9: owner decision 2026-12-11 (DEF-03): such a member has NOT stopped coming -> not listed.
    PERFORM pg_temp.rec('BQ-03k', 'VR-36, AMB-06', 'Q3 edge: a member who has BOOKED a future class is not "stopped coming" (owner decision)',
                        'not listed', CASE WHEN v_reason IS NULL THEN 'not listed' ELSE 'listed as "' || v_reason || '"' END,
                        CASE WHEN v_reason IS NULL THEN 'PASS' ELSE 'FAIL' END);

    -- ================= Q4 =================
    PERFORM pg_temp.t_eq('BQ-04a', 'VR-37, FR-22', 'Q4: Kwame''s bookings, each exactly once (booking 95 absent)',
        (SELECT count(*) || ' rows / ' || count(DISTINCT booking_id) || ' bookings / 95 present: ' || bool_or(csv_booking_id = 95)::text FROM p9q.q4_base),
        '10 rows / 10 bookings / 95 present: false');
    PERFORM pg_temp.t_eq('BQ-04b', 'VR-37, RR-04', 'Q4 = independent answer from the raw CSV + plan_changes.csv (CSV id, plan when booked)',
        pg_temp.diff('p9q.q4_base', 'o_q4', 'csv_booking_id, plan_when_booked'), '0 missing / 0 extra');
    PERFORM pg_temp.t_eq('BQ-04c', 'VR-37', 'Q4 every row has class, time, trainer and a plan; rows in booking order',
        (SELECT count(*) FILTER (WHERE class_name IS NULL OR class_starts_at_accra IS NULL OR trainer IS NULL OR plan_when_booked IS NULL)::text
              || ' incomplete / ' || count(*) FILTER (WHERE booked_at_accra < prev)::text || ' out of order'
           FROM (SELECT *, lag(booked_at_accra) OVER (ORDER BY rn) AS prev FROM p9q.q4_base) x), '0 incomplete / 0 out of order');
    PERFORM pg_temp.t_eq('BQ-04d', 'VR-37, AMB-06', 'Q4 edge: booked 2025-02-09 23:30 (before his change), class 2025-02-11 -> plan WHEN BOOKED',
        (SELECT booked_at_accra || ' / ' || class_starts_at_accra || ' / ' || plan_when_booked FROM p9q.q4_edge WHERE csv_booking_id IS NULL),
        '2025-02-09 23:30 / 2025-02-11 10:00 / PAY_AS_YOU_GO');
    PERFORM pg_temp.t_eq('BQ-04e', 'VR-37', 'Q4 e-mail typed in another case finds the same 10 bookings', pg_temp.diff('p9q.q4_base', 'p9q.q4_upper', 'booking_id, plan_when_booked'), '0 missing / 0 extra');
    PERFORM pg_temp.t_eq('BQ-04f', 'VR-37', 'Q4 unknown e-mail -> no rows (not an error)', pg_temp.n('p9q.q4_nomem'), '0');

    -- ================= Q5 =================
    PERFORM pg_temp.t_eq('BQ-05a', 'VR-38, FR-23', 'Q5: Yaa Boateng on 2025-02-01',
        (SELECT plan_code || ' [' || period_start || ', ' || period_end_exclusive || ')' FROM p9q.q5_base), 'MONTHLY [2025-01-20, 2025-02-14)');
    PERFORM pg_temp.t_eq('BQ-05b', 'VR-38, RR-04', 'Q5 = independent answer from plan_changes.csv',
        (SELECT plan_code FROM p9q.q5_base) || ' = ' ||
        (SELECT CASE WHEN date '2025-02-01' < changed_on THEN old_plan ELSE new_plan END FROM o_plan WHERE email = 'yaa.b@example.com'), 'MONTHLY = MONTHLY');
    PERFORM pg_temp.t_eq('BQ-05c', 'VR-38, AMB-05', 'Q5 around Yaa''s change: 02-13 / 02-14 (change day) | Kwame 02-09 / 02-10 (change day)',
        (SELECT plan_code FROM p9q.q5_yaa13) || ' / ' || (SELECT plan_code FROM p9q.q5_yaa14) || ' | ' ||
        (SELECT plan_code FROM p9q.q5_kw09) || ' / ' || (SELECT plan_code FROM p9q.q5_kw10),
        'MONTHLY / CLASS_PACK | PAY_AS_YOU_GO / MONTHLY');
    PERFORM pg_temp.t_eq('BQ-05d', 'VR-38', 'Q5 date before any known plan: member still returned, plan empty',
        (SELECT count(*) || ' row, plan ' || coalesce(max(plan_code), 'NULL') FROM p9q.q5_pre), '1 row, plan NULL');
    PERFORM pg_temp.t_eq('BQ-05e', 'VR-38', 'Q5 unknown e-mail -> no rows; e-mail in another case -> found', pg_temp.n('p9q.q5_nomem') || ' / ' || (SELECT plan_code FROM p9q.q5_upper), '0 / MONTHLY');
    PERFORM pg_temp.t_eq('BQ-05f', 'VR-38, NFR-07', 'Q5 never more than one row (one plan per date)',
        (SELECT max(n)::text FROM (SELECT count(*) AS n FROM p9q.q5_base UNION ALL SELECT count(*) FROM p9q.q5_yaa14 UNION ALL SELECT count(*) FROM p9q.q5_kw10
                                   UNION ALL SELECT count(*) FROM p9q.q5_upper UNION ALL SELECT count(*) FROM p9q.q5_edge) x), '1');

    -- ================= Time zone of the client session (OBS-09) =================
    FOR v IN SELECT unnest(ARRAY['1','2','3','4','5']) LOOP
        PERFORM pg_temp.t_eq('BQ-06' || v, 'VR-09, OBS-09', 'Q' || v || ' identical when the client session is in UTC+14 / UTC-11 (base data)',
            pg_temp.diff('p9q.q' || v || '_base', 'p9q.q' || v || '_tze', '*') || ' | ' || pg_temp.diff('p9q.q' || v || '_base', 'p9q.q' || v || '_tzw', '*'),
            '0 missing / 0 extra | 0 missing / 0 extra');
        PERFORM pg_temp.t_eq('BQ-07' || v, 'VR-09, OBS-09', 'Q' || v || ' identical in UTC+14 / UTC-11 (edge data, incl. 23:30 and 23:59 boundaries)',
            pg_temp.diff('p9q.q' || v || '_edge', 'p9q.q' || v || '_edgee', '*') || ' | ' || pg_temp.diff('p9q.q' || v || '_edge', 'p9q.q' || v || '_edgew', '*'),
            '0 missing / 0 extra | 0 missing / 0 extra');
    END LOOP;
END $$;

\ir _report.sql
