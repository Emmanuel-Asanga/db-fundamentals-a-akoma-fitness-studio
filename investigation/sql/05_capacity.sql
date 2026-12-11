-- Phase 3 / Activity 5: class-capacity investigation
-- Read-only: SELECT statements only.
-- Run from the project folder:
--   psql -h localhost -U postgres -d akoma_scratch -f investigation/sql/05_capacity.sql
--
-- Definitions used (from Activity 4 evidence and the project documents):
--   session  = class_name + class_datetime        (4E Q1-Q2: one class, one trainer,
--                                                   one capacity per date-time)
--   capacity = class_capacity of that session      (4C Q4: all valid integers;
--                                                   4E Q2: never contradictory)
--   booking  = every row of raw.class_bookings     (ASSUMPTION: the export has no
--                                                   status/cancellation column)
-- Member identity uses lower(member_email) for investigation only (4D issue #1).

\pset null '(null)'

\echo '=== Q1. Every session: bookings vs capacity ==='
WITH sessions AS (
    SELECT class_name, class_datetime,
           min(trainer)                         AS trainer,      -- single value per session (4E Q2)
           min(class_capacity)::int             AS capacity,     -- single value per session (4E Q2)
           count(*)                             AS booking_rows,
           count(DISTINCT lower(member_email))  AS distinct_members
    FROM raw.class_bookings
    GROUP BY class_name, class_datetime
)
SELECT class_datetime, class_name, trainer, capacity, booking_rows, distinct_members,
       capacity - booking_rows                                   AS places_left,
       round(100.0 * booking_rows / capacity, 1)                 AS fill_pct,
       CASE WHEN booking_rows > capacity THEN 'OVER CAPACITY'
            WHEN booking_rows = capacity THEN 'full'
            ELSE '' END                                          AS status
FROM sessions
ORDER BY class_datetime;

\echo '=== Q2. Cross-check: do the per-session counts add back up to every row? ==='
SELECT count(DISTINCT (class_name, class_datetime)) AS sessions,
       count(*)                                     AS booking_rows_total
FROM raw.class_bookings;

\echo '=== Q3. Sessions where booking rows exceed capacity ==='
SELECT class_name, class_datetime,
       min(class_capacity)::int                                   AS capacity,
       count(*)                                                   AS booking_rows,
       count(*) - min(class_capacity)::int                        AS over_by,
       count(DISTINCT lower(member_email))                        AS distinct_members,
       string_agg(booking_id, ', ' ORDER BY booking_id::int)      AS booking_ids
FROM raw.class_bookings
GROUP BY class_name, class_datetime
HAVING count(*) > min(class_capacity)::int
ORDER BY class_datetime;

\echo '=== Q4. Sessions where DISTINCT MEMBERS exceed capacity (ignores double bookings) ==='
SELECT class_name, class_datetime,
       min(class_capacity)::int                                   AS capacity,
       count(DISTINCT lower(member_email))                        AS distinct_members
FROM raw.class_bookings
GROUP BY class_name, class_datetime
HAVING count(DISTINCT lower(member_email)) > min(class_capacity)::int
ORDER BY class_datetime;

\echo '=== Q5. Every booking in an over-capacity session (exact rows) ==='
\echo '    position = order by booking_id; positions above capacity are flagged.'
\echo '    (ASSUMPTION: booking_id order = order of booking; no booking timestamp exists.)'
WITH over AS (
    SELECT class_name, class_datetime, min(class_capacity)::int AS capacity
    FROM raw.class_bookings
    GROUP BY class_name, class_datetime
    HAVING count(*) > min(class_capacity)::int
)
SELECT b.load_row_no, b.booking_id, b.member_name, b.member_email,
       b.class_name, b.class_datetime, b.trainer, b.class_capacity,
       row_number() OVER (PARTITION BY b.class_name, b.class_datetime
                          ORDER BY b.booking_id::int)             AS position,
       CASE WHEN row_number() OVER (PARTITION BY b.class_name, b.class_datetime
                                    ORDER BY b.booking_id::int) > o.capacity
            THEN '<-- beyond capacity' ELSE '' END                AS flag
FROM raw.class_bookings b
JOIN over o ON o.class_name = b.class_name AND o.class_datetime = b.class_datetime
ORDER BY b.class_datetime, b.booking_id::int;

\echo '=== Q6. The Pilates 2025-02-04 12:00 session (double booking 6 & 95): full detail ==='
SELECT load_row_no, booking_id, member_name, member_email, class_capacity
FROM raw.class_bookings
WHERE class_name = 'Pilates' AND class_datetime = '2025-02-04 12:00'
ORDER BY booking_id::int;
