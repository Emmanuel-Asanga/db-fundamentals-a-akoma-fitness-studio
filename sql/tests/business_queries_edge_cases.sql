-- =====================================================================
-- Phase 7 - edge-case tests for sql/business_queries.sql
--
-- Each scenario changes data INSIDE a transaction, runs the real
-- business_queries.sql against it, and ROLLS BACK. Nothing is kept.
-- Compare each result with the EXPECT lines printed before it.
--
-- Run from the repository root, as a superuser (the setup bypasses the
-- "no change to past bookings" triggers for test data only):
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f sql/tests/business_queries_edge_cases.sql
--
-- Why triggers are bypassed: every seeded class is in the past, and the
-- database correctly refuses to cancel or create bookings for classes that
-- have started (AK002). SET LOCAL session_replication_role = replica turns
-- triggers off for this transaction only; CHECK, UNIQUE, FK and EXCLUDE
-- constraints still apply. The audit trigger is off too, so no audit rows
-- are written for test data. Identity values used by the rolled-back
-- inserts are not reused (harmless gaps in ids).
-- No row is identified by a surrogate id: bookings by their CSV id,
-- members by e-mail, sessions by class + start time.
-- =====================================================================

\set ECHO none
\pset footer on
\set sys_staff '(SELECT staff_id FROM akoma.staff WHERE role = ''system'')'

\echo '#####################################################################'
\echo '# BASELINE (before any test)'
\echo '#####################################################################'
SELECT
    (SELECT count(*) FROM akoma.booking)                                   AS bookings,
    (SELECT count(*) FROM akoma.booking WHERE status = 'cancelled')        AS cancelled_bookings,
    (SELECT count(*) FROM akoma.class_session)                             AS sessions,
    (SELECT count(*) FROM akoma.class_session WHERE status = 'cancelled')  AS cancelled_sessions,
    (SELECT count(*) FROM akoma.member WHERE status = 'anonymised')        AS anonymised_members,
    (SELECT count(*) FROM akoma.trainer)                                   AS trainers,
    (SELECT count(*) FROM akoma.membership_period)                         AS plan_periods;


\echo ''
\echo '#####################################################################'
\echo '# S1 CANCELLATIONS'
\echo '#   a) CSV booking 86 (Akosua, Strength 2025-02-07 12:00) cancelled'
\echo '#   b) Pilates 2025-02-04 12:00 cancelled by the studio'
\echo '#   c) all 7 bookings of Esi Quaye cancelled (CSV 4,11,41,56,58,64,73)'
\echo '#   d) CSV booking 40 (Kwame, Pilates 2025-02-14 18:00) cancelled'
\echo '# EXPECT'
\echo '#   Q1 20 rows. Strength 02-07 7/8 87.5. Pilates 02-04 session_status'
\echo '#      cancelled, 5/8 62.5 (bookings kept). HIIT 02-03 4/10 40.0.'
\echo '#      Yoga 02-05 8/12 66.7. Pilates 02-14 3/8 37.5 (Esi + Kwame).'
\echo '#      Pilates 02-19 3/8 37.5. Yoga 02-20 3/12 25.0. Pilates 02-24 5/8'
\echo '#      62.5. Yoga 02-25 5/12 41.7. Sum of booked = 91 - 9 = 82.'
\echo '#   Q2 Comfort A. 32, Daniel K. 26, Priscilla O. 19 (= 77): the 5 bookings on'
\echo '#      the studio-cancelled Pilates 02-04 (Comfort A.) are not credited'
\echo '#      (AMB-48, 2026-12-12; was 37 / 82 before).'
\echo '#   Q3 4 rows: Esi Quaye "only cancelled bookings" + the usual 3.'
\echo '#   Q4 10 rows; CSV 40 booking_status cancelled, still MONTHLY.'
\echo '#   Q5 (on 2025-02-13) Yaa MONTHLY [2025-01-20, 2025-02-14).'
\echo '#####################################################################'
BEGIN;
SET LOCAL session_replication_role = replica;
UPDATE akoma.booking
SET    status = 'cancelled', cancelled_at = booked_at, cancelled_by_member_id = member_id
WHERE  legacy_booking_id IN (86, 40)
   OR  member_id = (SELECT member_id FROM akoma.member WHERE email = 'esi.q@example.com');
UPDATE akoma.class_session AS cs
SET    status = 'cancelled', cancelled_at = cs.starts_at - interval '1 day', cancelled_by_staff_id = :sys_staff
FROM   akoma.class_type AS ct
WHERE  ct.class_type_id = cs.class_type_id
  AND  ct.name = 'Pilates'
  AND  cs.starts_at = TIMESTAMP '2025-02-04 12:00' AT TIME ZONE 'Africa/Accra';
SET LOCAL session_replication_role = origin;
\set q5_on_date '2025-02-13'
\ir ../business_queries.sql
ROLLBACK;


\echo ''
\echo '#####################################################################'
\echo '# S2 ZERO ACTIVITY AND PRIVACY'
\echo '#   a) two new trainers with no sessions (TEST trainer A, B)'
\echo '#   b) the TEST FIXTURE member is anonymised'
\echo '# EXPECT'
\echo '#   Q1 unchanged: 20 rows, TEST FIXTURE session 0/10 0.0.'
\echo '#   Q2 5 rows: 44 / 27 / 20, then both TEST trainers 0 at rank 4 (tie).'
\echo '#   Q3 2 rows: Abena Osei, Kojo Anane (anonymised member not listed).'
\echo '#   Q4 unchanged: 10 rows.'
\echo '#   Q5 (on 2025-01-19) Yaa: one row, plan columns empty (before her'
\echo '#      first recorded period).'
\echo '#####################################################################'
BEGIN;
SET LOCAL session_replication_role = replica;
WITH new_staff AS (
    INSERT INTO akoma.staff (full_name, role)
    VALUES ('TEST trainer A', 'general'), ('TEST trainer B', 'general')
    RETURNING staff_id
)
INSERT INTO akoma.trainer (trainer_id)
SELECT staff_id FROM new_staff;
UPDATE akoma.member
SET    status = 'anonymised', full_name = 'Anonymised member', email = NULL, phone = NULL
WHERE  email = 'never.booked@fixture.test';
SET LOCAL session_replication_role = origin;
\set q5_on_date '2025-01-19'
\ir ../business_queries.sql
ROLLBACK;


\echo ''
\echo '#####################################################################'
\echo '# S3 DATE BOUNDARIES'
\echo '#   a) 1-minute Strength classes (Priscilla O.) at 2025-01-31 23:59,'
\echo '#      2025-02-28 23:59 and 2025-03-01 00:00 (Accra), no bookings'
\echo '#   b) 1-minute Yoga classes (Daniel K.) at 2025-01-28 23:59 booked by'
\echo '#      Kojo, and 2025-01-29 00:00 booked by Abena'
\echo '#   c) Kwame books Spin 2025-02-11 18:00 on 2025-02-09 10:00'
\echo '#      (day before his plan change on 2025-02-10)'
\echo '#   d) Kwame books the 2025-01-20 class on 2025-01-15 (no plan recorded)'
\echo '# EXPECT'
\echo '#   Q1 21 rows: the 2025-02-28 23:59 class is listed (0/8); the 01-31'
\echo '#      and 03-01 classes are not. Spin 02-11 3/10 30.0.'
\echo '#   Q2 Comfort A. 44, Daniel K. 28, Priscilla O. 20.'
\echo '#   Q3 2 rows: TEST FIXTURE member, Kojo Anane (last class'
\echo '#      2025-01-28 23:59). Abena is no longer listed (29 Jan 00:00 is'
\echo '#      inside the window).'
\echo '#   Q4 12 rows: the 2025-01-15 booking first with empty plan columns;'
\echo '#      the 2025-02-09 booking for the 02-11 class shows PAY_AS_YOU_GO.'
\echo '#   Q5 (on 2025-02-14, change day) Yaa CLASS_PACK [2025-02-14, open).'
\echo '#####################################################################'
BEGIN;
SET LOCAL session_replication_role = replica;
INSERT INTO akoma.class_session
       (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
SELECT ct.class_type_id, tr.trainer_id,
       slot.local_start AT TIME ZONE 'Africa/Accra',
       (slot.local_start + interval '1 minute') AT TIME ZONE 'Africa/Accra',
       8, 'in_person', :sys_staff
FROM (VALUES ('Strength', 'Priscilla O.', TIMESTAMP '2025-01-31 23:59'),
             ('Strength', 'Priscilla O.', TIMESTAMP '2025-02-28 23:59'),
             ('Strength', 'Priscilla O.', TIMESTAMP '2025-03-01 00:00'),
             ('Yoga',     'Daniel K.',    TIMESTAMP '2025-01-28 23:59'),
             ('Yoga',     'Daniel K.',    TIMESTAMP '2025-01-29 00:00')) AS slot(class_name, trainer_name, local_start)
JOIN akoma.class_type AS ct            ON ct.name = slot.class_name
JOIN akoma.staff      AS trainer_staff ON trainer_staff.full_name = slot.trainer_name
JOIN akoma.trainer    AS tr            ON tr.trainer_id = trainer_staff.staff_id;
INSERT INTO akoma.booking (member_id, session_id, booked_at, booked_by_member_id)
SELECT m.member_id, cs.session_id, booking_slot.booked_local AT TIME ZONE 'Africa/Accra', m.member_id
FROM (VALUES ('kojo.a@example.com',  'Yoga', TIMESTAMP '2025-01-28 23:59', TIMESTAMP '2025-01-28 23:59'),
             ('abena.o@example.com', 'Yoga', TIMESTAMP '2025-01-29 00:00', TIMESTAMP '2025-01-29 00:00'),
             ('kwame.o@example.com', 'Spin', TIMESTAMP '2025-02-11 18:00', TIMESTAMP '2025-02-09 10:00'),
             ('kwame.o@example.com', 'Yoga', TIMESTAMP '2025-01-20 07:00', TIMESTAMP '2025-01-15 09:00'))
       AS booking_slot(email, class_name, class_local, booked_local)
JOIN akoma.member        AS m  ON m.email = booking_slot.email
JOIN akoma.class_type    AS ct ON ct.name = booking_slot.class_name
JOIN akoma.class_session AS cs ON cs.class_type_id = ct.class_type_id
                              AND cs.starts_at = booking_slot.class_local AT TIME ZONE 'Africa/Accra';
SET LOCAL session_replication_role = origin;
\set q5_on_date '2025-02-14'
\ir ../business_queries.sql
ROLLBACK;


\echo ''
\echo '#####################################################################'
\echo '# S4 ONE PLAN PER DATE IS GUARANTEED'
\echo '#   A second, overlapping plan period for Yaa [2025-02-01, 2025-02-05)'
\echo '# EXPECT  PASS S4 (refused with 23P01 ex_membership_period_no_overlap)'
\echo '#####################################################################'
BEGIN;
SET LOCAL session_replication_role = replica;
DO $$
BEGIN
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, end_date, recorded_by_staff_id)
    SELECT m.member_id, p.plan_id, DATE '2025-02-01', DATE '2025-02-05',
           (SELECT staff_id FROM akoma.staff WHERE role = 'system')
    FROM akoma.member AS m, akoma.membership_plan AS p
    WHERE m.email = 'yaa.b@example.com' AND p.plan_code = 'PAY_AS_YOU_GO';
    RAISE NOTICE 'FAIL S4: overlapping plan period was accepted - Q4/Q5 could return two plans';
EXCEPTION WHEN exclusion_violation THEN
    RAISE NOTICE 'PASS S4: overlapping period refused (%): Q4/Q5 can never return two plans for one date', SQLERRM;
END
$$;
ROLLBACK;


\echo ''
\echo '#####################################################################'
\echo '# AFTER ALL TESTS - must equal BASELINE (everything rolled back)'
\echo '#####################################################################'
SELECT
    (SELECT count(*) FROM akoma.booking)                                   AS bookings,
    (SELECT count(*) FROM akoma.booking WHERE status = 'cancelled')        AS cancelled_bookings,
    (SELECT count(*) FROM akoma.class_session)                             AS sessions,
    (SELECT count(*) FROM akoma.class_session WHERE status = 'cancelled')  AS cancelled_sessions,
    (SELECT count(*) FROM akoma.member WHERE status = 'anonymised')        AS anonymised_members,
    (SELECT count(*) FROM akoma.trainer)                                   AS trainers,
    (SELECT count(*) FROM akoma.membership_period)                         AS plan_periods;
