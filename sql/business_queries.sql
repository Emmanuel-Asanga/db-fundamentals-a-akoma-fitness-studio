-- =====================================================================
-- Akoma Fitness Studio - Phase 7: SQL answers to BUSINESS_QUESTIONS.md
-- Schema: db/schema. PostgreSQL 16 or later (tested on 16.15 and 18.7).
-- Reference date ("today"): 2025-02-28. "Last month" = February 2025.
-- All times are interpreted in the studio's zone, Africa/Accra (AMB-08).
-- Run: psql -U postgres -d akoma -f sql/business_queries.sql
-- =====================================================================


-- =====================================================================
-- Q1. How full was each class last month?
--     "For every class session in February, the number booked against
--      its capacity, as a percentage. Include sessions nobody booked."
-- =====================================================================
-- Q1: Occupancy of every February 2025 session (booked vs capacity, %), including unbooked and studio-cancelled sessions.
SELECT
    cs.session_id,
    ct.name                                                                    AS class_name,
    trainer_staff.full_name                                                    AS trainer,
    to_char(cs.starts_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI')    AS starts_at_accra,
    cs.delivery_mode,
    cs.status                                                                  AS session_status,
    COUNT(b.booking_id)                                                        AS booked,
    cs.capacity,
    cs.capacity - COUNT(b.booking_id)                                          AS spaces_remaining,
    ROUND(100.0 * COUNT(b.booking_id) / cs.capacity, 1)                        AS occupancy_pct
FROM akoma.class_session AS cs
JOIN akoma.class_type    AS ct            ON ct.class_type_id       = cs.class_type_id
JOIN akoma.staff         AS trainer_staff ON trainer_staff.staff_id = cs.trainer_id
LEFT JOIN akoma.booking  AS b             ON b.session_id           = cs.session_id
                                         AND b.status               = 'booked'
WHERE cs.starts_at >= TIMESTAMP '2025-02-01 00:00' AT TIME ZONE 'Africa/Accra'
  AND cs.starts_at <  TIMESTAMP '2025-03-01 00:00' AT TIME ZONE 'Africa/Accra'
GROUP BY cs.session_id, ct.name, trainer_staff.full_name
ORDER BY cs.starts_at, cs.session_id;

-- Key SQL concepts
-- * Driving table = class_session: every February session must appear, so
--   bookings come in through a LEFT JOIN. An INNER JOIN keeps only sessions
--   with at least one booking and silently drops the empty one.
-- * b.status = 'booked' sits in the ON clause, not in WHERE. For a session
--   with no bookings the LEFT JOIN produces one row of NULLs; WHERE
--   b.status = 'booked' would test NULL = 'booked' (not true) and remove it,
--   turning the outer join back into an inner join.
-- * COUNT(b.booking_id) counts only non-NULL values -> 0 for the empty
--   session. COUNT(*) counts the NULL row itself -> 1 (wrong).
-- * 100.0 (numeric) avoids integer division: 5 / 8 = 0 in integers.
-- * Half-open date range [1 Feb, 1 Mar) in Accra time: includes all of
--   28 Feb; BETWEEN '2025-02-01' AND '2025-02-28' stops at 28 Feb 00:00.
-- * Inner joins to class_type and staff are safe: both FKs are NOT NULL,
--   so every session has exactly one class type and one trainer.
--   trainer_id is also staff_id (trainer is a specialisation of staff).
-- * GROUP BY cs.session_id (the primary key) lets PostgreSQL output the
--   other class_session columns, which depend on it.
-- * Business rules: only 'booked' places count (CAP-02, same rule as the
--   capacity trigger); studio-cancelled sessions are listed and labelled
--   by session_status (RPT-01, AMB-28) - their % shows how full they were
--   when cancelled.
--
-- Verification (2026-12-11, replica built from db/schema + db/seed with
-- fixtures, PostgreSQL 16; seed checks C1-C11 PASS) and repeated on the
-- real akoma database (PostgreSQL 18) on 2026-12-11: identical 20 rows.
-- Only session_id differs (2050-2069 on akoma): identity values are used up
-- by rolled-back dry runs, so tests identify sessions by class + start time,
-- never by a hard-coded id.
-- * 20 rows = 20 February sessions (21 sessions in total; the 2025-01-20
--   session is correctly excluded).
-- * Sum of booked = 91 = count of 'booked' bookings on February sessions
--   (no duplicate counting; also = 44 + 27 + 20 from Q2's expectation,
--   because no seeded class was cancelled by the studio - Q2 counts only
--   classes that went ahead, AMB-48).
-- * Strength 2025-02-07 12:00 = 8/8, 100.0 %, 0 spaces (AMB-03: not 112.5 %).
-- * Pilates 2025-02-04 12:00 = 5/8, 62.5 %.
-- * TEST FIXTURE session 2025-02-28 18:00 = 0/10, 0.0 %.
-- * Wrong variants checked: INNER JOIN -> 19 rows; status filter in WHERE
--   -> 19 rows; COUNT(*) -> 1 for the empty session; BETWEEN -> 19 rows.
-- * Edge cases (inside BEGIN ... ROLLBACK): one Strength booking cancelled
--   -> 7/8, 87.5 %; Pilates 2025-02-04 cancelled by the studio -> still
--   listed, session_status = cancelled, 5/8. Data unchanged after rollback.


-- =====================================================================
-- Q2. Which trainers are the most booked?
--     "Trainers ranked by bookings in February."
-- =====================================================================
-- Q2: Trainers ranked by the number of active bookings on their February 2025 classes that went ahead (trainers with none rank last at 0).
SELECT
    RANK() OVER (ORDER BY COUNT(b.booking_id) DESC)  AS booking_rank,
    tr.trainer_id,
    trainer_staff.full_name                          AS trainer,
    COUNT(b.booking_id)                              AS february_bookings
FROM akoma.trainer            AS tr
JOIN akoma.staff              AS trainer_staff ON trainer_staff.staff_id = tr.trainer_id
LEFT JOIN akoma.class_session AS cs            ON cs.trainer_id = tr.trainer_id
                                              AND cs.starts_at >= TIMESTAMP '2025-02-01 00:00' AT TIME ZONE 'Africa/Accra'
                                              AND cs.starts_at <  TIMESTAMP '2025-03-01 00:00' AT TIME ZONE 'Africa/Accra'
                                              AND cs.status    = 'scheduled'   -- only classes that went ahead (AMB-48)
LEFT JOIN akoma.booking       AS b             ON b.session_id = cs.session_id
                                              AND b.status     = 'booked'
GROUP BY tr.trainer_id, trainer_staff.full_name
ORDER BY booking_rank, trainer;

-- Key SQL concepts
-- * There is no booking -> trainer link (MODEL sec. 7, SCH-01): the path is
--   trainer -> class_session -> booking. Each booking belongs to exactly one
--   session and each session to one trainer, so the joins cannot count a
--   booking twice.
-- * Driving table = trainer, so a trainer with no February sessions or no
--   bookings still appears with 0 and ranks last. "Ranked" implies the full
--   list; nothing extra is invented, and with the current data all three
--   trainers have bookings, so the output is the same either way.
-- * All filters (February dates, class went ahead, 'booked') are in the ON clauses. In
--   WHERE, cs.starts_at would be NULL for a trainer with no February
--   sessions, and the trainer would vanish (same trap as Q1).
-- * RANK() OVER (ORDER BY ... DESC) gives tied trainers the same rank and
--   skips the next number (1, 1, 3) - standard "competition" ranking, so
--   the owner sees a tie instead of an arbitrary order. ORDER BY trainer
--   then makes tied rows appear in a stable, alphabetical order.
-- * Only 'booked' places count (CAP-02), and only on classes that went
--   ahead (cs.status = 'scheduled', AMB-48). If the studio cancels a class,
--   its bookings keep status 'booked', but the trainer never taught them,
--   so Q2 leaves them out - the same rule Q3 uses. Q1 still lists the
--   cancelled class, labelled, because Q1 is about how full each class was.
--   The seed data has no cancelled classes, so the February result is the
--   same either way.
--
-- Verification (2026-12-11, replica; confirmed on the real akoma database
-- 2026-12-11: identical result, only surrogate ids differ)
-- * Comfort A. 44 (rank 1), Daniel K. 27 (rank 2), Priscilla O. 20 (rank 3)
--   = MODEL sec. 14 S-30 and seed check C6. 44 + 27 + 20 = 91 = Q1 total.
-- * Edge cases (inside BEGIN ... ROLLBACK):
--   - two extra trainers with no sessions -> both listed, 0 bookings, both
--     rank 4 (tie handled). Wrong variants: inner joins -> 3 rows; date
--     filter in WHERE -> 3 rows (zero-booking trainers lost).
--   - one Comfort A. booking cancelled -> 43 (cancelled not counted).
--   - Pilates 2025-02-04 12:00 (Comfort A., 5 bookings) cancelled by the
--     studio -> Comfort A. 39 (44 - 5, worked out from the CSV on
--     2026-12-12; AMB-48).


-- =====================================================================
-- Q3. Which members have quietly stopped coming?
--     "Members with no booking in the last 30 days, including members
--      who have never booked."
-- =====================================================================
-- Q3: Members (not anonymised) with no active booking for a class that went ahead in the 30 days to 2025-02-28 and none already made for a later class, including members who never booked.
SELECT
    m.member_id,
    m.full_name,
    m.email,
    mp_plan.plan_code                                                               AS plan_on_reference_date,
    to_char(last_class.last_class_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI') AS last_booked_class,
    CASE
        WHEN NOT EXISTS (SELECT 1 FROM akoma.booking AS any_b
                         WHERE any_b.member_id = m.member_id
                           AND any_b.booked_at < TIMESTAMP '2025-03-01 00:00' AT TIME ZONE 'Africa/Accra')
            THEN 'never booked'   -- as of the reference date (DEF-03)
        WHEN last_class.last_class_at IS NULL
            THEN 'only cancelled bookings'
        ELSE 'no booking in window'
    END                                                                             AS reason
FROM akoma.member AS m
LEFT JOIN akoma.membership_period AS mp
       ON mp.member_id = m.member_id
      AND daterange(mp.start_date, mp.end_date, '[)') @> DATE '2025-02-28'
LEFT JOIN akoma.membership_plan AS mp_plan
       ON mp_plan.plan_id = mp.plan_id
LEFT JOIN LATERAL (
        SELECT MAX(cs.starts_at) AS last_class_at
        FROM akoma.booking       AS b
        JOIN akoma.class_session AS cs ON cs.session_id = b.session_id
        WHERE b.member_id = m.member_id
          AND b.status    = 'booked'
          AND cs.status   = 'scheduled'   -- a class the studio cancelled did not happen (D-05)
          AND cs.starts_at < TIMESTAMP '2025-03-01 00:00' AT TIME ZONE 'Africa/Accra'
     ) AS last_class ON true
WHERE m.status = 'active'
  AND NOT EXISTS (
        SELECT 1
        FROM akoma.booking       AS recent_b
        JOIN akoma.class_session AS recent_cs ON recent_cs.session_id = recent_b.session_id
        WHERE recent_b.member_id  = m.member_id
          AND recent_b.status     = 'booked'
          AND recent_cs.status    = 'scheduled'   -- a studio-cancelled class is not "coming" (D-05, D-11)
          AND recent_cs.starts_at >= TIMESTAMP '2025-01-29 00:00' AT TIME ZONE 'Africa/Accra'
          -- DEF-03 (my decision, found in verification): no upper bound on the
          -- class date. A member who, by the reference date, has already booked
          -- a LATER class has not stopped coming, so is not listed (before the
          -- fix they were listed as "only cancelled bookings").
          AND recent_b.booked_at  <  TIMESTAMP '2025-03-01 00:00' AT TIME ZONE 'Africa/Accra'
     )
ORDER BY last_class.last_class_at NULLS FIRST, m.full_name;

-- How this query reads the question
-- The brief says "no booking in the last 30 days". Taken word for word,
-- that would list a member whose only class was cancelled by the studio,
-- or who has already booked next week. Neither has stopped coming, so the
-- query answers what the owner means: "who has not been coming, and has
-- nothing booked either?" Each choice below is one sentence of that.
--
-- What counts as "coming"
-- * A place the member still holds (status 'booked'). Places the member
--   cancelled do not count, so someone who only cancelled is listed.
-- * On a class that went ahead. If the studio cancelled the class, the
--   member did not come, so that booking is ignored (Q2 uses the same
--   rule; Q1 still lists the cancelled class).
-- * For a class that started in the 30 days up to the end of 28 Feb 2025
--   (Accra time), i.e. from 29 Jan 00:00. We measure the CLASS date, not
--   the day the booking was typed in: "coming" is about turning up.
-- * Or for any later class, as long as the booking was made by 28 Feb.
--   Someone with a class booked for next week has not stopped coming. We
--   only use bookings made by 28 Feb, so the answer is what the owner
--   could have known that day.
--
-- Who is listed
-- * Every member who has none of the above, including members who never
--   booked at all.
-- * Not members who asked to be erased (status 'anonymised'): they have
--   no contact details and must not be chased.
-- * Members who joined after 28 Feb would show as "never booked": the CSV
--   has no real join date (created_at is the load date). With real join
--   dates, add  AND m.created_at < DATE '2025-03-01'.
--
-- Extra columns, to help the owner decide what to do
-- * plan_on_reference_date: the member's plan on 28 Feb, or empty if they
--   had none (they have left, rather than quietly stopped). Shown, not
--   filtered, so the owner decides.
-- * last_booked_class: the last class they held a place on that went ahead.
-- * reason: "never booked" (no booking at all), "only cancelled bookings",
--   or "no booking in window".
--
-- SQL notes
-- * "No recent booking" is about a row that is missing, so it is written
--   NOT EXISTS (an anti-join). It is true for a member with no bookings at
--   all, so never-booked members come for free. NOT IN would return
--   nothing if the subquery ever produced a NULL; NOT EXISTS has no such
--   trap. A LEFT JOIN ... WHERE b.booking_id IS NULL gives the same 3
--   members (checked).
-- * LEFT JOIN LATERAL finds each member's last class. It is extra detail
--   and does not change who is listed.
-- * The plan on 28 Feb uses a half-open date range: [start, end) @> date
--   means "the period contains that date".
--
-- Verification (2026-12-11, replica; confirmed on the real akoma database
-- 2026-12-11: identical result, only surrogate ids differ)
-- * Result: TEST FIXTURE member (never booked), Abena Osei and Kojo Anane
--   (last class 2025-01-20 07:00) = MODEL sec. 14 S-28. The other 9 members
--   each have 7-15 booked classes in the window.
-- * Wrong variants: INNER JOIN + HAVING -> 2 rows (never-booked member
--   lost); LEFT JOIN with the window filter in WHERE -> 0 rows.
-- * Edge cases (inside BEGIN ... ROLLBACK):
--   E1 boundary - Kojo booked a class at 2025-01-28 23:59 (outside window)
--      -> still listed; Abena booked a class at 2025-01-29 00:00 (inside)
--      -> no longer listed. (First attempt used 30-minute test classes for
--      the same trainer; ex_class_session_trainer_no_overlap refused them -
--      the schema rule working. Re-run with 1-minute classes.)
--   E2 cancelled - all 7 of Esi Quaye's bookings cancelled -> Esi listed.
--      ISSUE FOUND: first version labelled her "never booked". Corrected:
--      "never booked" now means no booking rows at all; she shows
--      "only cancelled bookings".
--   E3 anonymised - test member anonymised -> no longer listed.


-- =====================================================================
-- Q4. A member's booking history, for a disputed charge.
--     "Every booking Kwame Owusu has made, with the class, the time, and
--      the plan he was on when he made it."
-- =====================================================================
-- Parameter: member e-mail (psql variable; default Kwame Owusu). Override:
--   psql -d akoma -v member_email=someone@example.com -f sql/business_queries.sql
-- In Java (JDBC) the same query takes the e-mail as a ? placeholder.
\if :{?member_email}
\else
\set member_email 'kwame.o@example.com'
\endif
-- Q4: Every booking a member has made (cancelled ones included), with class, time, trainer and the plan they were on when they made it.
SELECT
    b.booking_id,
    b.legacy_booking_id                                                         AS csv_booking_id,
    m.full_name                                                                 AS member,
    to_char(b.booked_at  AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI')     AS booked_at_accra,
    ct.name                                                                     AS class_name,
    trainer_staff.full_name                                                     AS trainer,
    to_char(cs.starts_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI')     AS class_starts_at_accra,
    b.status                                                                    AS booking_status,
    to_char(b.cancelled_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI')   AS cancelled_at_accra,
    cs.status                                                                   AS session_status,
    plan.plan_code                                                              AS plan_when_booked,
    plan.plan_name                                                              AS plan_name_when_booked
FROM akoma.member        AS m
JOIN akoma.booking       AS b             ON b.member_id            = m.member_id
JOIN akoma.class_session AS cs            ON cs.session_id          = b.session_id
JOIN akoma.class_type    AS ct            ON ct.class_type_id       = cs.class_type_id
JOIN akoma.staff         AS trainer_staff ON trainer_staff.staff_id = cs.trainer_id
LEFT JOIN akoma.membership_period AS mp
       ON mp.member_id = m.member_id
      AND daterange(mp.start_date, mp.end_date, '[)') @> (b.booked_at AT TIME ZONE 'Africa/Accra')::date
LEFT JOIN akoma.membership_plan AS plan
       ON plan.plan_id = mp.plan_id
WHERE m.email = lower(btrim(:'member_email'))
ORDER BY b.booked_at, b.booking_id;

-- Key SQL concepts
-- * The member is found by e-mail, not by name: e-mail is UNIQUE (stored
--   lower-case), names are not. lower(btrim(...)) matches the stored form,
--   so ' KWAME.O@Example.com ' finds the same member.
-- * "Every booking" = no status filter: cancelled bookings stay in the
--   history with their cancellation time (bookings are never deleted,
--   BKG-01) - in a dispute the cancellation is often the point.
-- * The plan is NOT the member's current plan. It is reconstructed from
--   membership_period: the period whose half-open range [start_date,
--   end_date) contains the date the booking was MADE (booked_at in Accra
--   time; "when he made it", AMB-06). end_date NULL = still open.
-- * Half-open range: on a change day (Kwame 2025-02-10) only the NEW period
--   contains the date (AMB-05: new plan from the start of the change day).
-- * Exactly one plan per booking: ex_membership_period_no_overlap makes
--   overlapping periods impossible, so this join cannot duplicate rows.
-- * LEFT JOIN to the period: a booking made on a day with no recorded plan
--   is still shown (plan NULL) - a history must never hide a booking.
-- * Why reconstructing history matters: the export only ever showed the
--   CURRENT plan. If Kwame disputes a pay-as-you-go charge for 3-7 Feb, the
--   current plan (MONTHLY) would wrongly suggest those classes were covered
--   by his monthly fee.
--
-- Verification (2026-12-11, replica; confirmed on the real akoma database
-- 2026-12-11: identical 10 rows, only surrogate ids differ)
-- * 10 rows. CSV bookings 2, 6, 12, 87 (3-7 Feb) -> PAY_AS_YOU_GO;
--   26, 40, 48, 51, 69, 74 (10-25 Feb) -> MONTHLY; booking 95 (refused
--   duplicate) absent = MODEL sec. 14 S-17 and seed check C7.
-- * Source periods: PAY_AS_YOU_GO [2025-01-20, 2025-02-10), MONTHLY
--   [2025-02-10, open).
-- * Wrong variants: join to current plan (end_date IS NULL) -> all 10
--   MONTHLY (wrong for 2, 6, 12, 87); join periods without a date
--   condition -> 20 rows (every booking doubled); inclusive end
--   (BETWEEN start_date AND end_date) -> booking 26 on the change day
--   matches 2 periods.
-- * Edge cases (inside BEGIN ... ROLLBACK):
--   E1 cancelled - booking 40 cancelled -> still listed, status cancelled,
--      cancellation time shown. (First setup set cancelled_at before
--      booked_at; ck_booking_cancelled_after_booked refused it - the rule
--      working. Re-run in the right order.)
--   E2 booked 2025-02-09 (PAY_AS_YOU_GO) for a class on 2025-02-11 (after
--      the change) -> PAY_AS_YOU_GO: the plan follows when the booking was
--      made, not the class date.
--   E3 booking made 2025-01-15, before any recorded period -> listed with
--      plan NULL, not dropped.
--   E4 member with no bookings -> 0 rows, no error; mixed-case e-mail with
--      spaces -> same 10 rows.


-- =====================================================================
-- Q5. Which plan was a member on, on a given date?
--     "For example, Yaa Boateng on 2025-02-01."
-- =====================================================================
-- Parameters (psql variables; defaults = the example in the question):
--   psql -d akoma -v q5_member_email=kwame.o@example.com -v q5_on_date=2025-02-09 -f sql/business_queries.sql
-- In Java (JDBC) the e-mail and the date are ? placeholders.
\if :{?q5_member_email}
\else
\set q5_member_email 'yaa.b@example.com'
\endif
\if :{?q5_on_date}
\else
\set q5_on_date '2025-02-01'
\endif
-- Q5: The membership plan a member was on, on a given date (one row; plan NULL if no period covered that date).
SELECT
    m.full_name                     AS member,
    m.email,
    CAST(:'q5_on_date' AS date)     AS on_date,
    plan.plan_code,
    plan.plan_name,
    mp.start_date                   AS period_start,
    mp.end_date                     AS period_end_exclusive
FROM akoma.member AS m
LEFT JOIN akoma.membership_period AS mp
       ON mp.member_id = m.member_id
      AND daterange(mp.start_date, mp.end_date, '[)') @> CAST(:'q5_on_date' AS date)
LEFT JOIN akoma.membership_plan AS plan
       ON plan.plan_id = mp.plan_id
WHERE m.email = lower(btrim(:'q5_member_email'));

-- Key SQL concepts
-- * Current plan vs plan on a date: the current plan is simply the open
--   period (end_date IS NULL). A historical question needs the period whose
--   range CONTAINS the date - Yaa's current plan is CLASS_PACK, but on
--   2025-02-01 she was on MONTHLY.
-- * daterange(start_date, end_date, '[)') is half-open: start included,
--   end excluded, NULL end = no end yet. @> means "range contains date".
--   This one expression handles both boundaries AND the open period;
--   hand-written versions get one of them wrong (see verification).
-- * The change day belongs to the new plan only (AMB-05): on 2025-02-14
--   Yaa is on CLASS_PACK, not both.
-- * At most one row: ex_membership_period_no_overlap (EXCLUDE USING gist)
--   makes overlapping periods for one member impossible, so no DISTINCT,
--   LIMIT 1 or "pick the latest" logic is needed - and none would be safe.
-- * LEFT JOIN from member: a known member with no plan on that date still
--   returns a row (plan NULL) - "no plan" is an answer, distinct from
--   "member not found" (0 rows).
--
-- Verification (2026-12-11, replica; on the real akoma database 2026-12-11
-- the parameterised run Kwame / 2025-02-09 -> PAY_AS_YOU_GO, period
-- [2025-01-20, 2025-02-10) - correct, the day before his change.
-- Default run (Yaa / 2025-02-01) on akoma 2026-12-11: MONTHLY,
-- [2025-01-20, 2025-02-14) - confirmed.)
-- * Yaa on 2025-02-01 -> MONTHLY, period [2025-01-20, 2025-02-14)
--   = MODEL sec. 14 S-14 and seed check C8.
-- * Boundaries: 2025-01-19 -> no plan (before first period);
--   2025-01-20 -> MONTHLY (start included); 2025-02-13 -> MONTHLY;
--   2025-02-14 -> CLASS_PACK (end excluded, change day = new plan);
--   2025-02-28 -> CLASS_PACK (open period).
-- * Wrong variants: current plan (end_date IS NULL) -> CLASS_PACK;
--   BETWEEN start_date AND end_date on 2025-02-14 -> 2 plans;
--   start_date <= d AND end_date > d -> 0 rows on 2025-02-28 (open period
--   lost because NULL > d is not true).
-- * Unknown e-mail -> 0 rows, no error.
-- * Overlap attempt (inside BEGIN ... ROLLBACK): a second period for Yaa
--   [2025-02-01, 2025-02-05) -> refused, 23P01
--   ex_membership_period_no_overlap. Two plans on one date cannot exist.
