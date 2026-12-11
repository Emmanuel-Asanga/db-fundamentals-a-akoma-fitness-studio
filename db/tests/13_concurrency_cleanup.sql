-- =====================================================================
-- 13_concurrency_cleanup.sql  -  DESTRUCTIVE, but ONLY for the fixture rows
-- created by 13_concurrency_setup.sql (identified by the "CONCURRENCY TEST"
-- labels and @concurrency.test emails). Nothing else is touched.
-- Deletes children before parents so every RESTRICT foreign key is satisfied;
-- no foreign key is changed or disabled. One transaction: all or nothing.
-- =====================================================================
\set ON_ERROR_STOP 1
BEGIN;

DELETE FROM akoma.booking
WHERE  session_id IN (SELECT cs.session_id FROM akoma.class_session cs JOIN akoma.class_type ct USING (class_type_id)
                      WHERE ct.name = 'CONCURRENCY TEST class');
DELETE FROM akoma.class_session
WHERE  class_type_id IN (SELECT class_type_id FROM akoma.class_type WHERE name = 'CONCURRENCY TEST class');
DELETE FROM akoma.class_type WHERE name = 'CONCURRENCY TEST class';
DELETE FROM akoma.trainer
WHERE  trainer_id IN (SELECT staff_id FROM akoma.staff WHERE full_name = 'CONCURRENCY TEST trainer');
DELETE FROM akoma.staff  WHERE full_name = 'CONCURRENCY TEST trainer';
DELETE FROM akoma.member WHERE email LIKE '%@concurrency.test';

COMMIT;

-- Expected: every count 0
SELECT (SELECT count(*) FROM akoma.member WHERE email LIKE '%@concurrency.test')          AS members_left,
       (SELECT count(*) FROM akoma.staff  WHERE full_name = 'CONCURRENCY TEST trainer')    AS staff_left,
       (SELECT count(*) FROM akoma.class_type WHERE name = 'CONCURRENCY TEST class')        AS class_types_left;
