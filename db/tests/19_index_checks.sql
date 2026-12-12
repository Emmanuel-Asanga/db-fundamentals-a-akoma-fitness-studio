-- =====================================================================
-- 19_index_checks.sql - NON-DESTRUCTIVE (everything ends in ROLLBACK).
-- With a handful of rows PostgreSQL reads whole tables because that is
-- cheaper than using an index, so plans on tiny data prove nothing. This
-- script loads synthetic volume INSIDE one transaction:
--   20 trainers, 2,000 future sessions, 500 members, 500 plan periods,
--   20,000 bookings (each through the real capacity + audit triggers)
-- then shows each query plan WITH the new indexes, drops them (still inside
-- the transaction) and shows the plan WITHOUT them. ROLLBACK at the end
-- undoes the data AND the DROP INDEX: nothing is kept.
-- Takes roughly 10-60 seconds (20,000 audited, capacity-checked bookings).
-- =====================================================================
\set ON_ERROR_STOP 1
\timing on
BEGIN;

SELECT akoma.set_actor_staff(staff_id) FROM akoma.staff WHERE role = 'system';

-- ---------- synthetic volume ----------
INSERT INTO akoma.staff (full_name, role)
SELECT 'IDX trainer ' || g, 'general' FROM generate_series(1, 20) g;
INSERT INTO akoma.trainer (trainer_id)
SELECT staff_id FROM akoma.staff WHERE full_name LIKE 'IDX trainer %';
INSERT INTO akoma.class_type (name) VALUES ('IDX class');
INSERT INTO akoma.room (name)   -- one room per trainer: an in-person session must name one (AK014)
SELECT 'IDX room ' || g FROM generate_series(1, 20) g;
INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit) VALUES ('IDX_PLAN', 'IDX plan', 'per month');

-- 2,000 sessions: blocks of 20 at the same time, one per trainer and room, blocks 2 h apart (no overlap)
WITH t AS (SELECT staff_id, row_number() OVER (ORDER BY staff_id) - 1 AS n
           FROM akoma.staff WHERE full_name LIKE 'IDX trainer %'),
     r AS (SELECT room_id, row_number() OVER (ORDER BY room_id) - 1 AS n
           FROM akoma.room WHERE name LIKE 'IDX room %')
INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
SELECT ct.class_type_id, t.staff_id,
       date_trunc('hour', now()) + interval '1 day' + (g / 20) * interval '2 hours',
       date_trunc('hour', now()) + interval '1 day' + (g / 20) * interval '2 hours' + interval '1 hour',
       30, 'in_person', t.staff_id, r.room_id
FROM   generate_series(0, 1999) g
JOIN   t ON t.n = g % 20
JOIN   r ON r.n = t.n
CROSS  JOIN akoma.class_type ct WHERE ct.name = 'IDX class';

INSERT INTO akoma.member (full_name, email)
SELECT 'IDX member ' || g, 'idx.member' || g || '@index.test' FROM generate_series(1, 500) g;

INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
SELECT m.member_id, p.plan_id, DATE '2025-01-20', s.staff_id
FROM akoma.member m, akoma.membership_plan p, akoma.staff s
WHERE m.email LIKE '%@index.test' AND p.plan_code = 'IDX_PLAN' AND s.role = 'system';

-- 20,000 bookings: each member books 40 different sessions (self-booking).
-- 2026-12-12 (AMB-46): a member may not hold two overlapping classes, so each
-- member's 40 sessions are in 40 DIFFERENT 2-hour blocks: block = (7 rn + 13 k)
-- mod 100 is distinct for k = 1..40 (13 and 100 share no factor); the session
-- within the block is the member's lane rn mod 20. At most 25 members share a
-- lane, so no session (capacity 30) can be full.
WITH m AS (SELECT member_id, row_number() OVER (ORDER BY member_id) AS rn FROM akoma.member WHERE email LIKE '%@index.test'),
     s AS (SELECT session_id, row_number() OVER (ORDER BY starts_at, session_id) - 1 AS sn
           FROM akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id) WHERE ct.name = 'IDX class')
INSERT INTO akoma.booking (member_id, session_id, booked_by_member_id)
SELECT m.member_id, s.session_id, m.member_id
FROM   m CROSS JOIN generate_series(1, 40) k
JOIN   s ON s.sn = ((m.rn * 7 + k * 13) % 100) * 20 + (m.rn % 20);

ANALYZE akoma.booking;
ANALYZE akoma.class_session;
ANALYZE akoma.audit_log;
ANALYZE akoma.membership_period;

SELECT (SELECT count(*) FROM akoma.class_session) AS sessions,
       (SELECT count(*) FROM akoma.booking)       AS bookings,
       (SELECT count(*) FROM akoma.audit_log)     AS audit_rows,
       (SELECT max(c) FROM (SELECT count(*) c FROM akoma.booking GROUP BY session_id) x) AS max_bookings_in_one_session;

-- sample keys for the queries
SELECT min(session_id) AS sid FROM akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id) WHERE ct.name = 'IDX class' \gset
SELECT min(member_id) AS mid FROM akoma.member WHERE email LIKE '%@index.test' \gset
SELECT max(booking_id) AS bid FROM akoma.booking \gset
SELECT (date_trunc('hour', now()) + interval '3 days')::text AS day_from \gset

\echo ''
\echo '================ WITH the Activity 6 indexes ================'
\echo '--- Q1 capacity trigger / BQ1: active bookings of one session'
EXPLAIN (ANALYZE, COSTS OFF, BUFFERS OFF) SELECT count(*) FROM akoma.booking WHERE session_id = :sid AND status = 'booked';
\echo '--- Q2 BQ4: one member''s booking history in time order'
EXPLAIN (ANALYZE, COSTS OFF, BUFFERS OFF) SELECT booking_id, session_id, booked_at, status FROM akoma.booking WHERE member_id = :mid ORDER BY booked_at;
\echo '--- Q3 BQ1/BQ2: sessions starting within one day'
EXPLAIN (ANALYZE, COSTS OFF, BUFFERS OFF) SELECT session_id, trainer_id FROM akoma.class_session WHERE starts_at >= :'day_from'::timestamptz AND starts_at < :'day_from'::timestamptz + interval '1 day';
\echo '--- Q4 dispute: audit history of one booking'
EXPLAIN (ANALYZE, COSTS OFF, BUFFERS OFF) SELECT * FROM akoma.audit_log WHERE entity_name = 'booking' AND record_id = :bid ORDER BY changed_at;
\echo '--- Q5 BQ5: plan on a date (uses the EXISTING exclusion-constraint index; nothing new needed)'
EXPLAIN (ANALYZE, COSTS OFF, BUFFERS OFF) SELECT plan_id FROM akoma.membership_period WHERE member_id = :mid AND daterange(start_date, end_date, '[)') @> DATE '2025-02-01';

-- Remove the four new indexes INSIDE this transaction (undone by ROLLBACK)
DROP INDEX akoma.ix_booking_session_status;
DROP INDEX akoma.ix_booking_member_booked_at;
DROP INDEX akoma.ix_class_session_starts_at;
DROP INDEX akoma.ix_audit_log_entity_record;

\echo ''
\echo '================ WITHOUT them (same data, same queries) ================'
\echo '--- Q1'
EXPLAIN (ANALYZE, COSTS OFF, BUFFERS OFF) SELECT count(*) FROM akoma.booking WHERE session_id = :sid AND status = 'booked';
\echo '--- Q2'
EXPLAIN (ANALYZE, COSTS OFF, BUFFERS OFF) SELECT booking_id, session_id, booked_at, status FROM akoma.booking WHERE member_id = :mid ORDER BY booked_at;
\echo '--- Q3'
EXPLAIN (ANALYZE, COSTS OFF, BUFFERS OFF) SELECT session_id, trainer_id FROM akoma.class_session WHERE starts_at >= :'day_from'::timestamptz AND starts_at < :'day_from'::timestamptz + interval '1 day';
\echo '--- Q4'
EXPLAIN (ANALYZE, COSTS OFF, BUFFERS OFF) SELECT * FROM akoma.audit_log WHERE entity_name = 'booking' AND record_id = :bid ORDER BY changed_at;

ROLLBACK;

-- After ROLLBACK: the four indexes are back, the synthetic data is gone.
SELECT indexname FROM pg_indexes
WHERE  schemaname = 'akoma' AND indexname LIKE 'ix\_%'
ORDER  BY 1;
SELECT count(*) AS idx_members_left FROM akoma.member WHERE email LIKE '%@index.test';
