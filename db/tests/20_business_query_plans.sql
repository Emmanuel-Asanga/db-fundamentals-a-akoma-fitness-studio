-- =====================================================================
-- 20_business_query_plans.sql - NON-DESTRUCTIVE (everything ends in ROLLBACK).
-- Query plans (EXPLAIN ANALYZE, with buffers) of the five business queries,
-- run from the committed sql/business_queries.sql itself, on synthetic
-- HISTORICAL volume, first WITH the four db/schema/19_indexes.sql indexes,
-- then WITHOUT them (dropped inside the transaction).
--
-- 19_index_checks.sql plans simplified access patterns on future sessions.
-- The business queries report on February 2025, so this script loads past
-- data instead. The database rightly refuses bookings for classes that have
-- started (AK002), so the load runs with SET LOCAL session_replication_role
-- = replica: triggers (including foreign-key triggers and the audit) are off
-- for this transaction only; CHECK, UNIQUE and EXCLUDE constraints still apply,
-- and the data is built to satisfy the foreign keys. ROLLBACK undoes all of it.
--
-- Volume (about 100 times the real studio): 20 trainers, 20 sessions a day
-- for two years (2023-03-01 .. 2025-02-28, 14,620 sessions), 3,000 members
-- with a plan period each, 12 bookings per session (175,440, 1 in 10
-- cancelled), on top of the seed.
--
-- Plans come from auto_explain at NOTICE level, so they are printed by psql
-- (stderr) and no query text is copied here. Headings use \warn (stderr).
-- Run from the repository root, as a superuser, on a seeded THROW-AWAY build,
-- keeping stderr and discarding the query rows:
--   psql -X -d <throwaway> -v ON_ERROR_STOP=1 -f db/tests/20_business_query_plans.sql 2> plans.txt > /dev/null
-- =====================================================================
\set ON_ERROR_STOP 1
SELECT current_database() = 'akoma' AS is_akoma \gset
\if :is_akoma
    \warn 'Refused: run this on a throw-away build, not on akoma.'
    \quit
\endif

BEGIN;
SET LOCAL session_replication_role = replica;
SET LOCAL jit = off;   -- keeps the plans free of JIT timing noise

-- ---------- synthetic historical volume ----------
INSERT INTO akoma.staff (full_name, role)
SELECT 'VOL trainer ' || g, 'general' FROM generate_series(1, 20) g;
INSERT INTO akoma.trainer (trainer_id)
SELECT staff_id FROM akoma.staff WHERE full_name LIKE 'VOL trainer %';

-- each trainer teaches once a day, at a fixed hour: no trainer overlap
WITH t  AS (SELECT staff_id, row_number() OVER (ORDER BY staff_id) - 1 AS n
            FROM akoma.staff WHERE full_name LIKE 'VOL trainer %'),
     ct AS (SELECT class_type_id, row_number() OVER (ORDER BY class_type_id) - 1 AS n,
                   count(*) OVER () AS k
            FROM akoma.class_type)
INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
SELECT ct.class_type_id, t.staff_id,
       ((DATE '2023-03-01' + d) + make_interval(hours => (6 + t.n % 14)::int)) AT TIME ZONE 'Africa/Accra',
       ((DATE '2023-03-01' + d) + make_interval(hours => (7 + t.n % 14)::int)) AT TIME ZONE 'Africa/Accra',
       20, 'in_person', t.staff_id
FROM   generate_series(0, 730) d
CROSS  JOIN t
JOIN   ct ON ct.n = t.n % ct.k;

INSERT INTO akoma.member (full_name, email)
SELECT 'VOL member ' || g, 'vol.member' || g || '@volume.test' FROM generate_series(1, 3000) g;

WITH m AS (SELECT member_id, row_number() OVER (ORDER BY member_id) AS rn FROM akoma.member WHERE email LIKE '%@volume.test'),
     p AS (SELECT plan_id, row_number() OVER (ORDER BY plan_id) - 1 AS n, count(*) OVER () AS k FROM akoma.membership_plan)
INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
SELECT m.member_id, p.plan_id, DATE '2023-01-01', (SELECT staff_id FROM akoma.staff WHERE role = 'system')
FROM   m JOIN p ON p.n = m.rn % p.k;

-- 12 different members per session: (7 sn + 13 j) mod 3000 is distinct for j = 1..12
WITH m AS (SELECT member_id, row_number() OVER (ORDER BY member_id) - 1 AS mn FROM akoma.member WHERE email LIKE '%@volume.test'),
     s AS (SELECT session_id, starts_at, row_number() OVER (ORDER BY starts_at, session_id) AS sn
           FROM akoma.class_session WHERE trainer_id IN (SELECT staff_id FROM akoma.staff WHERE full_name LIKE 'VOL trainer %'))
INSERT INTO akoma.booking (member_id, session_id, booked_at, booked_by_member_id,
                           status, cancelled_at, cancelled_by_member_id)
SELECT m.member_id, s.session_id, s.starts_at - interval '2 days', m.member_id,
       CASE WHEN (s.sn + j) % 10 = 0 THEN 'cancelled' ELSE 'booked' END,
       CASE WHEN (s.sn + j) % 10 = 0 THEN s.starts_at - interval '1 day' END,
       CASE WHEN (s.sn + j) % 10 = 0 THEN m.member_id END
FROM   s CROSS JOIN generate_series(1, 12) j
JOIN   m ON m.mn = (s.sn * 7 + j * 13) % 3000;

ANALYZE akoma.member;
ANALYZE akoma.class_session;
ANALYZE akoma.booking;
ANALYZE akoma.membership_period;

SELECT (SELECT count(*) FROM akoma.class_session)     AS sessions,
       (SELECT count(*) FROM akoma.class_session
         WHERE starts_at >= TIMESTAMPTZ '2025-02-01 00:00+00' AND starts_at < TIMESTAMPTZ '2025-03-01 00:00+00') AS feb_2025_sessions,
       (SELECT count(*) FROM akoma.member)            AS members,
       (SELECT count(*) FROM akoma.booking)           AS bookings,
       (SELECT count(*) FROM akoma.membership_period) AS plan_periods \gset
\warn 'Volume: ':sessions' sessions (':feb_2025_sessions' in February 2025), ':members' members, ':bookings' bookings, ':plan_periods' plan periods'
SELECT version() AS pg_version \gset
\warn :pg_version

-- ---------- plans WITH the indexes ----------
LOAD 'auto_explain';
SET LOCAL auto_explain.log_level = notice;
SET LOCAL auto_explain.log_analyze = on;
SET LOCAL auto_explain.log_buffers = on;
SET LOCAL auto_explain.log_nested_statements = off;
\warn ''
\warn '================ WITH the four indexes of db/schema/19_indexes.sql ================'
SET LOCAL auto_explain.log_min_duration = 0;
\i sql/business_queries.sql
SET LOCAL auto_explain.log_min_duration = -1;

-- ---------- plans WITHOUT them (same data, same queries) ----------
DROP INDEX akoma.ix_booking_session_status;
DROP INDEX akoma.ix_booking_member_booked_at;
DROP INDEX akoma.ix_class_session_starts_at;
DROP INDEX akoma.ix_audit_log_entity_record;
\warn ''
\warn '================ WITHOUT them (dropped inside this transaction) ================'
SET LOCAL auto_explain.log_min_duration = 0;
\i sql/business_queries.sql
SET LOCAL auto_explain.log_min_duration = -1;

ROLLBACK;

-- After ROLLBACK: the indexes are back and the synthetic rows are gone.
SELECT count(*) AS ix_indexes FROM pg_indexes WHERE schemaname = 'akoma' AND indexname LIKE 'ix\_%' \gset
SELECT count(*) AS vol_members_left FROM akoma.member WHERE email LIKE '%@volume.test' \gset
\warn ''
\warn 'After ROLLBACK: ':ix_indexes' ix_ indexes in akoma, ':vol_members_left' synthetic members left'
