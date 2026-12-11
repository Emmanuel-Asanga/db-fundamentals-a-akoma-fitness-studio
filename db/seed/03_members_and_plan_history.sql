-- =====================================================================
-- 03_members_and_plan_history.sql
-- Members: one per e-mail ignoring case (merges KWAME.O@... into Kwame).
-- Plan history: first period [2025-01-20, ...) on the plan the member had
-- BEFORE any recorded change (old_plan), else their current_plan; then each
-- change in plan_changes.csv applied exactly as the application would:
-- close the open period on changed_on, open the new one on changed_on,
-- acting as the staff member named in the file.
-- =====================================================================
SELECT akoma.set_actor_staff(staff_id) FROM akoma.staff WHERE role = 'system';

INSERT INTO akoma.member (full_name, email, phone)
SELECT DISTINCT ON (lower(btrim(member_email)))
       btrim(member_name), lower(btrim(member_email)), btrim(member_phone)
FROM   legacy.class_bookings
ORDER  BY lower(btrim(member_email)), booking_id::integer;

INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
SELECT m.member_id, p.plan_id, DATE '2025-01-20', akoma.current_actor_staff_id()
FROM   akoma.member m
CROSS  JOIN LATERAL (
         SELECT coalesce(
                  (SELECT btrim(pc.old_plan) FROM legacy.plan_changes pc
                   WHERE lower(btrim(pc.member_email)) = m.email),
                  (SELECT btrim(b.current_plan) FROM legacy.class_bookings b
                   WHERE lower(btrim(b.member_email)) = m.email
                   ORDER BY b.booking_id::integer LIMIT 1)) AS plan_code
       ) first_plan
JOIN   akoma.membership_plan p ON p.plan_code = first_plan.plan_code
WHERE  m.email IN (SELECT lower(btrim(member_email)) FROM legacy.class_bookings);

DO $$
DECLARE
    r        record;
    v_staff  bigint;
    v_member bigint;
    v_closed integer;
BEGIN
    FOR r IN SELECT * FROM legacy.plan_changes ORDER BY changed_on::date, member_email LOOP
        SELECT staff_id INTO v_staff FROM akoma.staff
        WHERE  full_name = CASE btrim(r.changed_by)
                               WHEN 'Front desk (Esi)' THEN 'Esi (front desk)'
                               WHEN 'Owner'            THEN 'Owner (name not recorded)'
                           END;
        IF v_staff IS NULL THEN
            RAISE EXCEPTION 'plan_changes: unknown changed_by "%"', r.changed_by;
        END IF;
        SELECT member_id INTO v_member FROM akoma.member WHERE email = lower(btrim(r.member_email));
        IF v_member IS NULL THEN
            RAISE EXCEPTION 'plan_changes: unknown member "%"', r.member_email;
        END IF;

        PERFORM akoma.set_actor_staff(v_staff);   -- the audit shows who made the change

        UPDATE akoma.membership_period mp
        SET    end_date = r.changed_on::date
        FROM   akoma.membership_plan p
        WHERE  mp.member_id = v_member AND mp.end_date IS NULL
          AND  p.plan_id = mp.plan_id AND p.plan_code = btrim(r.old_plan);
        GET DIAGNOSTICS v_closed = ROW_COUNT;
        IF v_closed <> 1 THEN
            RAISE EXCEPTION 'plan_changes: % expected one open % period, found %', r.member_email, r.old_plan, v_closed;
        END IF;

        INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)
        SELECT v_member, plan_id, r.changed_on::date, v_staff
        FROM   akoma.membership_plan WHERE plan_code = btrim(r.new_plan);

        RAISE NOTICE 'plan change: % % -> % on % by staff %', r.member_email, r.old_plan, r.new_plan, r.changed_on, v_staff;
    END LOOP;
END
$$;

SELECT akoma.set_actor_staff(staff_id) FROM akoma.staff WHERE role = 'system';
