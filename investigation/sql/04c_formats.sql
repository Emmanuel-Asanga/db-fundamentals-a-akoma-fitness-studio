-- Phase 3 / Activity 4C: are numbers, dates, emails and phones in valid formats?
-- Read-only: SELECT statements only.
-- Run from the project folder:
--   psql -h localhost -U postgres -d akoma_scratch -f investigation/sql/04c_formats.sql
--
-- Two techniques used below:
--   "shape"  : regexp_replace(x, '[0-9]', '9', 'g') replaces every digit with 9,
--              so '2025-02-03 07:00' becomes '9999-99-99 99:99'. Grouping by shape
--              shows every distinct format in a column at a glance.
--   pg_input_is_valid(x, 'type') : asks PostgreSQL "could this text be converted
--              to that type?" and answers true/false WITHOUT raising an error,
--              so one bad value cannot stop the query.

\pset null '(null)'

\echo '=== Q1. booking_id: shapes found ==='
SELECT regexp_replace(booking_id, '[0-9]', '9', 'g') AS shape, count(*) AS rows
FROM raw.class_bookings GROUP BY 1 ORDER BY 2 DESC;

\echo '=== Q2. booking_id: values that are not whole numbers (exact rows) ==='
SELECT load_row_no, booking_id
FROM raw.class_bookings
WHERE booking_id !~ '^[0-9]+$'
ORDER BY load_row_no;

\echo '=== Q3. booking_id: range and gaps (only rows that are whole numbers) ==='
SELECT min(booking_id::int) AS lowest, max(booking_id::int) AS highest,
       count(*) AS ids, max(booking_id::int) - min(booking_id::int) + 1 - count(*) AS missing_numbers_in_range
FROM raw.class_bookings WHERE booking_id ~ '^[0-9]+$';

\echo '=== Q4. class_capacity: every distinct value and how often it appears ==='
SELECT class_capacity, pg_input_is_valid(class_capacity, 'integer') AS is_integer, count(*) AS rows
FROM raw.class_bookings GROUP BY class_capacity ORDER BY class_capacity;

\echo '=== Q5. class_datetime: shapes found ==='
SELECT regexp_replace(class_datetime, '[0-9]', '9', 'g') AS shape, count(*) AS rows
FROM raw.class_bookings GROUP BY 1 ORDER BY 2 DESC;

\echo '=== Q6. class_datetime: values that are not valid YYYY-MM-DD HH:MI timestamps (exact rows) ==='
SELECT load_row_no, booking_id, class_datetime
FROM raw.class_bookings
WHERE class_datetime !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$'
   OR NOT pg_input_is_valid(class_datetime, 'timestamp')
ORDER BY load_row_no;

\echo '=== Q7. class_datetime: earliest and latest valid session ==='
SELECT min(class_datetime::timestamp) AS earliest, max(class_datetime::timestamp) AS latest,
       count(DISTINCT class_datetime) AS distinct_datetimes
FROM raw.class_bookings
WHERE class_datetime ~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$' AND pg_input_is_valid(class_datetime, 'timestamp');

\echo '=== Q8. plan_changes.changed_on: shape and validity (all rows) ==='
SELECT load_row_no, changed_on, regexp_replace(changed_on, '[0-9]', '9', 'g') AS shape,
       (changed_on ~ '^\d{4}-\d{2}-\d{2}$' AND pg_input_is_valid(changed_on, 'date')) AS is_valid_iso_date
FROM raw.plan_changes ORDER BY load_row_no;

\echo '=== Q9. plans.price_ghs: is every price a valid, positive number? (all rows) ==='
SELECT load_row_no, plan, price_ghs,
       pg_input_is_valid(price_ghs, 'numeric') AS is_number,
       CASE WHEN pg_input_is_valid(price_ghs, 'numeric') THEN price_ghs::numeric > 0 END AS is_positive
FROM raw.plans ORDER BY load_row_no;

\echo '=== Q10. member_email: values that do not look like name@domain.tld (exact rows) ==='
SELECT load_row_no, booking_id, member_email
FROM raw.class_bookings
WHERE member_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'
ORDER BY load_row_no;

\echo '=== Q11. member_phone: shapes found ==='
SELECT regexp_replace(member_phone, '[0-9]', '9', 'g') AS shape, count(*) AS rows
FROM raw.class_bookings GROUP BY 1 ORDER BY 2 DESC;
