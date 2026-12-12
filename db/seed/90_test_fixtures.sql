-- =====================================================================
-- 90_test_fixtures.sql - OPTIONAL (run_seed.sql -v fixtures=true).
-- MODEL.md A9 / AMB-09: two clearly labelled TEST rows so BQ1 and BQ3 can
-- show "no activity" results. A third, the TEST FIXTURE room, is where the
-- Java demo (DaoDemo) holds its in-person sessions (AMB-01, AK014). They are NOT business data and say so in
-- their names. Warning: like all history, once committed they cannot be
-- deleted - only removed by rebuilding the database.
-- =====================================================================
SELECT akoma.set_actor_staff(staff_id) FROM akoma.staff WHERE role = 'system';

INSERT INTO akoma.member (full_name, email)
VALUES ('TEST FIXTURE - member who never booked', 'never.booked@fixture.test');

INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
SELECT m.member_id, p.plan_id, DATE '2025-01-20', akoma.current_actor_staff_id()
FROM   akoma.member m, akoma.membership_plan p
WHERE  m.email = 'never.booked@fixture.test' AND p.plan_code = 'PAY_AS_YOU_GO';

INSERT INTO akoma.class_type (name, default_capacity, default_duration_minutes)
VALUES ('TEST FIXTURE - empty session', 10, 60);

-- The empty session stays without a room, like every migrated 2025 session
-- (the system identity is the legacy import, exempt from AK014).
INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id)
SELECT ct.class_type_id, s.staff_id,
       TIMESTAMP '2025-02-28 18:00' AT TIME ZONE 'Africa/Accra',
       TIMESTAMP '2025-02-28 19:00' AT TIME ZONE 'Africa/Accra',
       10, 'in_person', akoma.current_actor_staff_id()
FROM   akoma.class_type ct, akoma.staff s
WHERE  ct.name = 'TEST FIXTURE - empty session' AND s.full_name = 'Comfort A.';

-- Only where rooms exist: the migration rehearsals seed schemas older than 008.
SELECT to_regclass('akoma.room') IS NOT NULL AS has_room_table \gset
\if :has_room_table
INSERT INTO akoma.room (name) VALUES ('TEST FIXTURE - room');
\endif
