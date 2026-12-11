-- =====================================================================
-- 04_sessions.sql - one session per distinct (class, date-time).
-- Times in the CSV are local studio time, Africa/Accra (UTC+0, A7).
-- ends_at = start + 60 minutes (A5). All in person (A7). Created by the
-- legacy import. The trainer no-overlap rule is checked by the database.
-- =====================================================================
SELECT akoma.set_actor_staff(staff_id) FROM akoma.staff WHERE role = 'system';

INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at,
                                 capacity, delivery_mode, created_by_staff_id)
SELECT ct.class_type_id,
       st.staff_id,
       b.class_datetime::timestamp AT TIME ZONE 'Africa/Accra',
       b.class_datetime::timestamp AT TIME ZONE 'Africa/Accra' + interval '60 minutes',
       b.class_capacity::integer,
       'in_person',
       akoma.current_actor_staff_id()
FROM  (SELECT DISTINCT btrim(class_name) AS class_name, btrim(trainer) AS trainer,
                       class_capacity, class_datetime
       FROM legacy.class_bookings) b
JOIN   akoma.class_type ct ON ct.name = b.class_name
JOIN   akoma.trainer t     ON true
JOIN   akoma.staff st      ON st.staff_id = t.trainer_id AND st.full_name = b.trainer
ORDER  BY b.class_datetime, b.class_name;
