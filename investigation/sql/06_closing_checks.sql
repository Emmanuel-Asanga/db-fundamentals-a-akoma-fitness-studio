-- Phase 3 / Activity 6: closing checks before the report is finalised
-- Read-only: SELECT statements only.
-- Run from the project folder:
--   psql -h localhost -U postgres -d akoma_scratch -f investigation/sql/06_closing_checks.sql

\pset null '(null)'

\echo '=== Q1. Which bookings belong to January sessions, and where are they in the file? ==='
-- Phase 2 lead: "Rows 84-85 (January) at file end". Not yet tested by SQL.
SELECT load_row_no, booking_id, member_name, class_name, class_datetime
FROM raw.class_bookings
WHERE class_datetime::timestamp < timestamp '2025-02-01'
ORDER BY load_row_no;

\echo '=== Q2. Rows whose session is EARLIER than the row before them in file order ==='
-- Shows where the file is not in chronological order (file order is not meaningful
-- if this returns rows; queries must sort by class_datetime explicitly).
SELECT load_row_no, booking_id, class_datetime, previous_row_datetime
FROM (
    SELECT load_row_no, booking_id, class_datetime,
           lag(class_datetime) OVER (ORDER BY load_row_no) AS previous_row_datetime
    FROM raw.class_bookings
) t
WHERE class_datetime::timestamp < previous_row_datetime::timestamp
ORDER BY load_row_no;

\echo '=== Q3. Final row counts (must still be 3 / 3 / 95) ==='
SELECT 'raw.plans' AS table_name, count(*) AS row_count FROM raw.plans
UNION ALL SELECT 'raw.plan_changes', count(*) FROM raw.plan_changes
UNION ALL SELECT 'raw.class_bookings', count(*) FROM raw.class_bookings;
