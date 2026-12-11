-- Phase 3 / Activity 4D: unexpected values and inconsistent spellings
-- Read-only: SELECT statements only.
-- Run from the project folder:
--   psql -h localhost -U postgres -d akoma_scratch -f investigation/sql/04d_unexpected_values.sql

\pset null '(null)'

\echo '=== Q1. current_plan: every distinct value and how often it appears ==='
SELECT current_plan, count(*) AS rows
FROM raw.class_bookings GROUP BY current_plan ORDER BY current_plan;

\echo '=== Q2. class_name: every distinct value and how often it appears ==='
SELECT class_name, count(*) AS rows
FROM raw.class_bookings GROUP BY class_name ORDER BY class_name;

\echo '=== Q3. trainer: every distinct value and how often it appears ==='
SELECT trainer, count(*) AS rows
FROM raw.class_bookings GROUP BY trainer ORDER BY trainer;

\echo '=== Q4. Spelling variants: values that differ only by case, spaces or punctuation ==='
-- "Normalised" = lower-case with everything except letters, digits and @ removed.
-- If two different stored spellings share one normalised form, they are probably
-- meant to be the same thing (e.g. 'Daniel K.' vs 'daniel k').
SELECT kv.key                                               AS column_name,
       lower(regexp_replace(kv.value, '[^a-zA-Z0-9@]', '', 'g')) AS normalised,
       count(DISTINCT kv.value)                             AS spellings,
       string_agg(DISTINCT kv.value, '  |  ')               AS variants_found
FROM raw.class_bookings AS t
CROSS JOIN LATERAL jsonb_each_text(to_jsonb(t)) AS kv
WHERE kv.key IN ('member_name', 'member_email', 'current_plan', 'class_name', 'trainer')
GROUP BY 1, 2
HAVING count(DISTINCT kv.value) > 1
ORDER BY 1, 2;

\echo '=== Q5. member_email: values containing capital letters (exact rows) ==='
SELECT load_row_no, booking_id, member_email
FROM raw.class_bookings
WHERE member_email <> lower(member_email)
ORDER BY load_row_no;

\echo '=== Q6. When are classes scheduled? (weekday and time of day) ==='
SELECT to_char(class_datetime::timestamp, 'ID Dy') AS weekday,
       to_char(class_datetime::timestamp, 'HH24:MI') AS time_of_day,
       count(*) AS booking_rows
FROM raw.class_bookings
GROUP BY 1, 2 ORDER BY 1, 2;

\echo '=== Q7. plan_changes: any change where old_plan equals new_plan? ==='
SELECT load_row_no, member_email, old_plan, new_plan, changed_on
FROM raw.plan_changes
WHERE old_plan = new_plan;

\echo '=== Q8. plan_changes.changed_by: every distinct value ==='
SELECT changed_by, count(*) AS rows
FROM raw.plan_changes GROUP BY changed_by ORDER BY changed_by;
