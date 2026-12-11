-- Phase 3 / Activity 4B: missing, blank and space-padded values
-- Read-only: SELECT statements only.
-- Run from the project folder:
--   psql -h localhost -U postgres -d akoma_scratch -f investigation/sql/04b_missing_values.sql
--
-- How the per-column checks work:
--   to_jsonb(t)          turns each row into a {column: value} object
--   - 'load_row_no'      removes our helper column (it never comes from the CSV)
--   jsonb_each_text(...) splits that object into one (key, value) row per column
-- So every column is checked by the same rules without writing them out 10 times.
--
--   null_values    : the field was empty in the CSV (loaded as NULL)
--   blank_values   : the field holds only spaces/tabs, or is an empty string
--   padded_values  : the value starts or ends with whitespace, e.g. ' MONTHLY'
--                    (looks right on screen, but will not match 'MONTHLY')

\pset null '(null)'

\echo '=== Q1. Missing / blank / padded values per column: raw.class_bookings ==='
SELECT kv.key                                                 AS column_name,
       count(*)                                               AS total_rows,
       count(*) FILTER (WHERE kv.value IS NULL)               AS null_values,
       count(*) FILTER (WHERE kv.value ~ '^\s*$')             AS blank_values,
       count(*) FILTER (WHERE kv.value ~ '^\s|\s$' AND kv.value !~ '^\s*$') AS padded_values
FROM raw.class_bookings AS t
CROSS JOIN LATERAL jsonb_each_text(to_jsonb(t) - 'load_row_no') AS kv
GROUP BY kv.key
ORDER BY kv.key;

\echo '=== Q2. Missing / blank / padded values per column: raw.plans ==='
SELECT kv.key                                                 AS column_name,
       count(*)                                               AS total_rows,
       count(*) FILTER (WHERE kv.value IS NULL)               AS null_values,
       count(*) FILTER (WHERE kv.value ~ '^\s*$')             AS blank_values,
       count(*) FILTER (WHERE kv.value ~ '^\s|\s$' AND kv.value !~ '^\s*$') AS padded_values
FROM raw.plans AS t
CROSS JOIN LATERAL jsonb_each_text(to_jsonb(t) - 'load_row_no') AS kv
GROUP BY kv.key
ORDER BY kv.key;

\echo '=== Q3. Missing / blank / padded values per column: raw.plan_changes ==='
SELECT kv.key                                                 AS column_name,
       count(*)                                               AS total_rows,
       count(*) FILTER (WHERE kv.value IS NULL)               AS null_values,
       count(*) FILTER (WHERE kv.value ~ '^\s*$')             AS blank_values,
       count(*) FILTER (WHERE kv.value ~ '^\s|\s$' AND kv.value !~ '^\s*$') AS padded_values
FROM raw.plan_changes AS t
CROSS JOIN LATERAL jsonb_each_text(to_jsonb(t) - 'load_row_no') AS kv
GROUP BY kv.key
ORDER BY kv.key;

\echo '=== Q4. Bookings missing any value other than member_notes (exact rows) ==='
SELECT load_row_no, booking_id, member_name, member_email, member_phone,
       current_plan, class_name, trainer, class_capacity, class_datetime
FROM raw.class_bookings
WHERE coalesce(trim(member_name),    '') = ''
   OR coalesce(trim(member_email),   '') = ''
   OR coalesce(trim(member_phone),   '') = ''
   OR coalesce(trim(current_plan),   '') = ''
   OR coalesce(trim(class_name),     '') = ''
   OR coalesce(trim(trainer),        '') = ''
   OR coalesce(trim(class_capacity), '') = ''
   OR coalesce(trim(class_datetime), '') = ''
ORDER BY load_row_no;
