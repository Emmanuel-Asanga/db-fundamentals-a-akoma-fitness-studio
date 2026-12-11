-- =====================================================================
-- 02_reference_data.sql - staff, trainers, class types, plans, prices.
-- Actor for the audit log: the "Legacy import" system identity.
-- =====================================================================
SELECT akoma.set_actor_staff(staff_id) FROM akoma.staff WHERE role = 'system';

-- Staff named in plan_changes.csv (AMB-23). Real full names are not in the
-- source; the names say so rather than inventing them.
INSERT INTO akoma.staff (full_name, role) VALUES
    ('Esi (front desk)',          'front_desk'),
    ('Owner (name not recorded)', 'owner');

-- Trainers (DEV-02: role general = no office access; teaching = trainer row).
INSERT INTO akoma.staff (full_name, role)
SELECT DISTINCT btrim(trainer), 'general' FROM legacy.class_bookings ORDER BY 1;

INSERT INTO akoma.trainer (trainer_id)
SELECT s.staff_id FROM akoma.staff s
WHERE  s.full_name IN (SELECT DISTINCT btrim(trainer) FROM legacy.class_bookings);

-- Class types. Default capacity taken from the data only when it is the same
-- for every session of that type (HAVING); otherwise the type would be missing
-- and the count check in 99_seed_checks.sql stops the load. 60 min = A5.
INSERT INTO akoma.class_type (name, default_capacity, default_duration_minutes)
SELECT btrim(class_name), min(class_capacity::integer), 60
FROM   legacy.class_bookings
GROUP  BY btrim(class_name)
HAVING count(DISTINCT class_capacity) = 1
ORDER  BY 1;

-- Plans. An unknown code gets plan_name NULL -> NOT NULL error -> load stops.
INSERT INTO akoma.membership_plan (plan_code, plan_name, billing_unit)
SELECT btrim(plan),
       CASE btrim(plan) WHEN 'MONTHLY'       THEN 'Monthly'
                        WHEN 'CLASS_PACK'    THEN 'Class pack'
                        WHEN 'PAY_AS_YOU_GO' THEN 'Pay as you go' END,
       btrim(billing)
FROM   legacy.plans;

-- Current prices, effective 2025-01-20 (A1: earliest date in the files).
-- Back-dated, so only the legacy import identity is allowed to record them.
INSERT INTO akoma.plan_price (plan_id, amount_ghs, effective_from, recorded_by_staff_id)
SELECT p.plan_id, l.price_ghs::numeric(10,2), DATE '2025-01-20', akoma.current_actor_staff_id()
FROM   legacy.plans l
JOIN   akoma.membership_plan p ON p.plan_code = btrim(l.plan);
