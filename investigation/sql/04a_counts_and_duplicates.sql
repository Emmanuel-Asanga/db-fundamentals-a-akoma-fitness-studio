-- Phase 3 / Activity 4A: row counts and duplicates
-- Read-only: this script only runs SELECT statements against the raw schema.
-- Run from the project folder:
--   psql -h localhost -U postgres -d akoma_scratch -f investigation/sql/04a_counts_and_duplicates.sql

\pset null '(null)'

\echo '=== Q1. How many rows does each raw table hold? ==='
SELECT 'raw.plans' AS table_name, count(*) AS row_count FROM raw.plans
UNION ALL
SELECT 'raw.plan_changes', count(*) FROM raw.plan_changes
UNION ALL
SELECT 'raw.class_bookings', count(*) FROM raw.class_bookings;

\echo '=== Q2. Does any booking_id appear more than once? ==='
SELECT booking_id,
       count(*)                                         AS times_used,
       string_agg(load_row_no::text, ', ' ORDER BY load_row_no) AS load_rows
FROM raw.class_bookings
GROUP BY booking_id
HAVING count(*) > 1
ORDER BY booking_id;

\echo '=== Q3. Are any booking_id values missing or blank? ==='
SELECT count(*) FILTER (WHERE booking_id IS NULL)       AS booking_id_null,
       count(*) FILTER (WHERE trim(booking_id) = '')    AS booking_id_blank
FROM raw.class_bookings;

\echo '=== Q4. Are any bookings identical in every column except booking_id? ==='
SELECT member_email, class_name, class_datetime,
       count(*)                                                  AS copies,
       string_agg(booking_id, ', ' ORDER BY load_row_no)         AS booking_ids,
       string_agg(load_row_no::text, ', ' ORDER BY load_row_no)  AS load_rows
FROM raw.class_bookings
GROUP BY member_name, member_email, member_phone, current_plan, class_name,
         trainer, class_capacity, class_datetime, member_notes
HAVING count(*) > 1
ORDER BY class_datetime, member_email;

\echo '=== Q5. Is the same member booked into the same class session more than once? ==='
SELECT member_email, class_name, class_datetime,
       count(*)                                                  AS bookings,
       string_agg(booking_id, ', ' ORDER BY load_row_no)         AS booking_ids
FROM raw.class_bookings
GROUP BY member_email, class_name, class_datetime
HAVING count(*) > 1
ORDER BY class_datetime, member_email;

\echo '=== Q6a. Does any plan code appear more than once in plans? ==='
SELECT plan, count(*) AS times_listed
FROM raw.plans
GROUP BY plan
HAVING count(*) > 1;

\echo '=== Q6b. Is any plan change recorded twice? ==='
SELECT member_email, old_plan, new_plan, changed_on, changed_by, count(*) AS copies
FROM raw.plan_changes
GROUP BY member_email, old_plan, new_plan, changed_on, changed_by
HAVING count(*) > 1;
