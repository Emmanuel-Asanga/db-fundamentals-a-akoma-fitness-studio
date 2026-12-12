-- =====================================================================
-- verify/90_akoma_readonly.sql - run against the REAL database "akoma".
-- BEGIN READ ONLY: PostgreSQL itself refuses any write in this transaction.
-- Confirms the committed seed and that history remains accessible.
-- =====================================================================
\set ON_ERROR_STOP 1
BEGIN READ ONLY;
DO $$
DECLARE v_text text; n bigint;
BEGIN
    IF current_database() <> 'akoma' THEN RAISE EXCEPTION 'run this against akoma'; END IF;

    -- A1 (OBS-20 fix): the SEED is intact. Counts only rows whose insert the audit log attributes to the
    -- "Legacy import" identity, so rows added later by real staff (e.g. the Java demo) no longer make A1 fail.
    SELECT format('members %s, sessions %s, bookings %s, refused %s, periods %s, notes %s',
                  (SELECT count(*) FROM akoma.audit_log a JOIN akoma.member x ON x.member_id = a.record_id
                    WHERE a.entity_name = 'member' AND a.action = 'insert' AND a.changed_by_staff_id = s.staff_id),
                  (SELECT count(*) FROM akoma.audit_log a JOIN akoma.class_session x ON x.session_id = a.record_id
                    WHERE a.entity_name = 'class_session' AND a.action = 'insert' AND a.changed_by_staff_id = s.staff_id),
                  (SELECT count(*) FROM akoma.audit_log a JOIN akoma.booking x ON x.booking_id = a.record_id
                    WHERE a.entity_name = 'booking' AND a.action = 'insert' AND a.changed_by_staff_id = s.staff_id),
                  (SELECT count(*) FROM legacy.booking_import_result WHERE outcome = 'refused'),
                  (SELECT count(*) FROM akoma.membership_period),   -- 3 seed plan changes are credited to real staff (CSV changed_by); the app never adds periods here
                  (SELECT count(*) FROM akoma_private.member_note))
    INTO v_text
    FROM akoma.staff s WHERE s.role = 'system';
    IF v_text <> 'members 12, sessions 21, bookings 93, refused 2, periods 15, notes 6' THEN
        RAISE EXCEPTION 'FAIL A1: seed rows %', v_text;
    END IF;
    RAISE NOTICE 'PASS A1: seed rows %; added since by staff: % members, % sessions, % bookings', v_text,
        (SELECT count(*) FROM akoma.member) - 12, (SELECT count(*) FROM akoma.class_session) - 21, (SELECT count(*) FROM akoma.booking) - 93;

    IF EXISTS (SELECT 1 FROM akoma.class_session cs
               WHERE (SELECT count(*) FROM akoma.booking b WHERE b.session_id = cs.session_id AND b.status = 'booked') > cs.capacity) THEN
        RAISE EXCEPTION 'FAIL A2: a session is over capacity';
    END IF;
    RAISE NOTICE 'PASS A2: no session is over capacity';

    -- every operational row has its "insert" audit entry
    SELECT sum(c) INTO n FROM (
        SELECT count(*) c FROM akoma.member x WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'member' AND a.record_id = x.member_id AND a.action = 'insert')
        UNION ALL SELECT count(*) FROM akoma.booking x WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'booking' AND a.record_id = x.booking_id AND a.action = 'insert')
        UNION ALL SELECT count(*) FROM akoma.class_session x WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'class_session' AND a.record_id = x.session_id AND a.action = 'insert')
        UNION ALL SELECT count(*) FROM akoma.membership_period x WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'membership_period' AND a.record_id = x.period_id AND a.action = 'insert')
        UNION ALL SELECT count(*) FROM akoma.plan_price x WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'plan_price' AND a.record_id = x.plan_price_id AND a.action = 'insert')
        UNION ALL SELECT count(*) FROM akoma_private.member_note x WHERE NOT EXISTS (SELECT 1 FROM akoma.audit_log a WHERE a.entity_name = 'member_note' AND a.record_id = x.note_id AND a.action = 'insert')
    ) t;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL A3: % rows without an audit entry', n; END IF;
    RAISE NOTICE 'PASS A3: every member, booking, session, plan period, price and note has its audit entry';

    IF EXISTS (SELECT 1 FROM akoma.audit_log WHERE entity_name = 'member_note' AND (old_values IS NOT NULL OR new_values IS NOT NULL))
    OR EXISTS (SELECT 1 FROM akoma.audit_log WHERE entity_name = 'member' AND (old_values ? 'email' OR new_values ? 'email')) THEN
        RAISE EXCEPTION 'FAIL A4: personal data or note content in the audit log';
    END IF;
    RAISE NOTICE 'PASS A4: no note content and no member e-mail in the audit log';
END
$$;

\echo '--- History remains accessible: Kwame''s bookings with the plan on the booking date ---'
SELECT b.legacy_booking_id AS csv_id, ct.name AS class,
       to_char(cs.starts_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI') AS starts,
       p.plan_code AS plan_when_booked, b.status
FROM   akoma.booking b
JOIN   akoma.member m ON m.member_id = b.member_id AND m.email = 'kwame.o@example.com'
JOIN   akoma.class_session cs USING (session_id)
JOIN   akoma.class_type ct USING (class_type_id)
LEFT   JOIN akoma.membership_period mp ON mp.member_id = m.member_id
       AND daterange(mp.start_date, mp.end_date, '[)') @> (b.booked_at AT TIME ZONE 'Africa/Accra')::date
LEFT   JOIN akoma.membership_plan p ON p.plan_id = mp.plan_id
ORDER  BY cs.starts_at;

\echo '--- Yaa Boateng: plan on 2025-02-01 ---'
SELECT m.full_name, p.plan_code, mp.start_date, mp.end_date
FROM   akoma.member m
JOIN   akoma.membership_period mp ON mp.member_id = m.member_id AND daterange(mp.start_date, mp.end_date, '[)') @> DATE '2025-02-01'
JOIN   akoma.membership_plan p ON p.plan_id = mp.plan_id
WHERE  m.email = 'yaa.b@example.com';

\echo '--- Price on 2025-02-01 ---'
SELECT DISTINCT ON (p.plan_code) p.plan_code, pp.amount_ghs, pp.effective_from
FROM   akoma.plan_price pp JOIN akoma.membership_plan p USING (plan_id)
WHERE  pp.effective_from <= DATE '2025-02-01'
ORDER  BY p.plan_code, pp.effective_from DESC;
ROLLBACK;
