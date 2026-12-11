-- Phase 3 / Activity 4E: consistency within and between datasets
-- Read-only: SELECT statements only.
-- Run from the project folder:
--   psql -h localhost -U postgres -d akoma_scratch -f investigation/sql/04e_relationships.sql
--
-- NOTE: 4D found one email stored in capitals (booking 95, 'KWAME.O@example.com').
-- Where a query compares members, it uses lower(member_email) so that variant is
-- treated as the same person FOR THIS INVESTIGATION ONLY. The stored data is not
-- changed. Queries that use exact values say so.

\pset null '(null)'

\echo '=== SESSIONS ==='
\echo '=== Q1. Does any date-time host more than one class? ==='
SELECT class_datetime,
       count(DISTINCT class_name)                          AS classes,
       string_agg(DISTINCT class_name, ', ')               AS class_names
FROM raw.class_bookings
GROUP BY class_datetime
HAVING count(DISTINCT class_name) > 1
ORDER BY class_datetime;

\echo '=== Q2. Does any session (class_name + class_datetime) show more than one trainer or capacity? ==='
SELECT class_name, class_datetime,
       count(DISTINCT trainer)                             AS trainers,
       string_agg(DISTINCT trainer, ', ')                  AS trainer_values,
       count(DISTINCT class_capacity)                      AS capacities,
       string_agg(DISTINCT class_capacity, ', ')           AS capacity_values
FROM raw.class_bookings
GROUP BY class_name, class_datetime
HAVING count(DISTINCT trainer) > 1 OR count(DISTINCT class_capacity) > 1
ORDER BY class_datetime;

\echo '=== Q3. Per class type: which trainers and capacities appear? ==='
SELECT class_name,
       count(DISTINCT class_datetime)                      AS sessions,
       string_agg(DISTINCT trainer, ', ')                  AS trainers,
       string_agg(DISTINCT class_capacity, ', ')           AS capacities
FROM raw.class_bookings
GROUP BY class_name
ORDER BY class_name;

\echo '=== MEMBERS ==='
\echo '=== Q4. How many distinct members? (exact email vs case-insensitive email) ==='
SELECT count(DISTINCT member_email)        AS exact_emails,
       count(DISTINCT lower(member_email)) AS case_insensitive_emails,
       count(DISTINCT member_name)         AS names,
       count(DISTINCT member_phone)        AS phones
FROM raw.class_bookings;

\echo '=== Q5. Does any member (case-insensitive email) have more than one name, phone or current_plan? ==='
SELECT lower(member_email)                                 AS member_email_ci,
       count(*)                                            AS booking_rows,
       string_agg(DISTINCT member_email, ' | ')            AS email_spellings,
       string_agg(DISTINCT member_name, ' | ')             AS names,
       string_agg(DISTINCT member_phone, ' | ')            AS phones,
       string_agg(DISTINCT current_plan, ' | ')            AS current_plans
FROM raw.class_bookings
GROUP BY lower(member_email)
HAVING count(DISTINCT member_email) > 1
    OR count(DISTINCT member_name)  > 1
    OR count(DISTINCT member_phone) > 1
    OR count(DISTINCT current_plan) > 1
ORDER BY 1;

\echo '=== Q6. Is any name or phone shared by more than one (case-insensitive) email? ==='
SELECT 'name' AS shared_by, member_name AS value,
       string_agg(DISTINCT lower(member_email), ', ') AS emails
FROM raw.class_bookings GROUP BY member_name
HAVING count(DISTINCT lower(member_email)) > 1
UNION ALL
SELECT 'phone', member_phone,
       string_agg(DISTINCT lower(member_email), ', ')
FROM raw.class_bookings GROUP BY member_phone
HAVING count(DISTINCT lower(member_email)) > 1
ORDER BY 1, 2;

\echo '=== Q7. Re-check of 4A Q5, case-insensitive: same member booked into the same session twice? ==='
SELECT lower(member_email) AS member_email_ci, class_name, class_datetime,
       count(*)                                            AS bookings,
       string_agg(booking_id, ', ' ORDER BY load_row_no)   AS booking_ids
FROM raw.class_bookings
GROUP BY lower(member_email), class_name, class_datetime
HAVING count(*) > 1
ORDER BY class_datetime;

\echo '=== REFERENCES BETWEEN DATASETS ==='
\echo '=== Q8. class_bookings.current_plan values with no matching plan in raw.plans (exact) ==='
SELECT b.current_plan, count(*) AS booking_rows
FROM raw.class_bookings b
LEFT JOIN raw.plans p ON p.plan = b.current_plan
WHERE p.plan IS NULL
GROUP BY b.current_plan;

\echo '=== Q9. plan_changes old_plan/new_plan values with no matching plan in raw.plans (exact) ==='
SELECT c.load_row_no, c.member_email, c.old_plan, c.new_plan,
       (po.plan IS NOT NULL) AS old_plan_found,
       (pn.plan IS NOT NULL) AS new_plan_found
FROM raw.plan_changes c
LEFT JOIN raw.plans po ON po.plan = c.old_plan
LEFT JOIN raw.plans pn ON pn.plan = c.new_plan
WHERE po.plan IS NULL OR pn.plan IS NULL;

\echo '=== Q10. plan_changes members: found in class_bookings? (exact and case-insensitive) ==='
SELECT c.load_row_no, c.member_email,
       EXISTS (SELECT 1 FROM raw.class_bookings b WHERE b.member_email = c.member_email)               AS found_exact,
       EXISTS (SELECT 1 FROM raw.class_bookings b WHERE lower(b.member_email) = lower(c.member_email)) AS found_case_insensitive
FROM raw.plan_changes c
ORDER BY c.load_row_no;

\echo '=== Q11. For members who changed plan: does current_plan in bookings agree with their latest change? ==='
WITH latest_change AS (
    SELECT DISTINCT ON (lower(member_email))
           lower(member_email) AS member_email_ci, new_plan, changed_on
    FROM raw.plan_changes
    ORDER BY lower(member_email), changed_on::date DESC
)
SELECT lc.member_email_ci, lc.changed_on, lc.new_plan AS plan_after_latest_change,
       string_agg(DISTINCT b.current_plan, ' | ')                            AS current_plan_in_bookings,
       count(*) FILTER (WHERE b.class_datetime::timestamp <  lc.changed_on::date) AS bookings_before_change,
       count(*) FILTER (WHERE b.class_datetime::timestamp >= lc.changed_on::date) AS bookings_on_or_after_change
FROM latest_change lc
LEFT JOIN raw.class_bookings b ON lower(b.member_email) = lc.member_email_ci
GROUP BY lc.member_email_ci, lc.changed_on, lc.new_plan
ORDER BY lc.member_email_ci;

\echo '=== Q12. Plan-change chains: does each old_plan match the previous new_plan for that member? ==='
SELECT lower(member_email) AS member_email_ci, changed_on, old_plan, new_plan,
       lag(new_plan) OVER (PARTITION BY lower(member_email) ORDER BY changed_on::date) AS previous_new_plan
FROM raw.plan_changes
ORDER BY 1, changed_on::date;
