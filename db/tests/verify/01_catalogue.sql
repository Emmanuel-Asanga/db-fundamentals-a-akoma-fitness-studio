-- =====================================================================
-- verify/01_catalogue.sql - READ-ONLY structural checks.
-- Every expected object exists; keys present; every FK action deliberate.
-- Runs against a database built by 00_build_all.sql (+ seed for legacy).
-- =====================================================================
\set ON_ERROR_STOP 1
BEGIN READ ONLY;

DO $$
DECLARE
    v_missing text;
    n integer;
BEGIN
    -- S1 tables
    SELECT string_agg(t, ', ') INTO v_missing
    FROM unnest(ARRAY['akoma.staff','akoma.trainer','akoma.member','akoma.membership_plan','akoma.plan_price',
                      'akoma.membership_period','akoma.class_type','akoma.class_session','akoma.booking',
                      'akoma.audit_log','akoma_private.member_note','akoma.room']) t
    WHERE to_regclass(t) IS NULL;
    IF v_missing IS NOT NULL THEN RAISE EXCEPTION 'FAIL S1: missing tables %', v_missing; END IF;
    RAISE NOTICE 'PASS S1: all 12 model tables exist (11 + room, AMB-01)';

    -- S2 every table in akoma/akoma_private has a primary key
    SELECT string_agg(c.oid::regclass::text, ', ') INTO v_missing
    FROM pg_class c JOIN pg_namespace ns ON ns.oid = c.relnamespace
    WHERE ns.nspname IN ('akoma','akoma_private') AND c.relkind = 'r'
      AND NOT EXISTS (SELECT 1 FROM pg_constraint k WHERE k.conrelid = c.oid AND k.contype = 'p');
    IF v_missing IS NOT NULL THEN RAISE EXCEPTION 'FAIL S2: no primary key on %', v_missing; END IF;
    RAISE NOTICE 'PASS S2: every table has a primary key';

    -- S3 foreign keys: 21, all RESTRICT except the deliberate NO ACTION note chain; none CASCADE/SET NULL
    SELECT count(*) INTO n FROM pg_constraint
    WHERE contype = 'f' AND connamespace IN ('akoma'::regnamespace, 'akoma_private'::regnamespace);
    -- Attendance improvement (20_attendance.sql): +5 RESTRICT foreign keys. Was 21.
    -- Rooms (AMB-01, 2026-12-12): +1 RESTRICT (fk_class_session_room). Was 26.
    IF n <> 27 THEN RAISE EXCEPTION 'FAIL S3a: % foreign keys (expected 27)', n; END IF;
    SELECT string_agg(conname, ', ') INTO v_missing FROM pg_constraint
    WHERE contype = 'f' AND connamespace IN ('akoma'::regnamespace, 'akoma_private'::regnamespace)
      AND NOT (confdeltype = 'r' OR (conname = 'fk_member_note_supersedes_same_member' AND confdeltype = 'a'))
       OR (contype = 'f' AND connamespace IN ('akoma'::regnamespace, 'akoma_private'::regnamespace) AND confupdtype <> 'r');
    IF v_missing IS NOT NULL THEN RAISE EXCEPTION 'FAIL S3b: unexpected FK actions on %', v_missing; END IF;
    RAISE NOTICE 'PASS S3: 27 foreign keys; ON DELETE RESTRICT except fk_member_note_supersedes_same_member (NO ACTION, deliberate); all ON UPDATE RESTRICT; no CASCADE or SET NULL';

    -- S4 exclusion constraints and key unique indexes
    SELECT string_agg(x, ', ') INTO v_missing FROM unnest(ARRAY[
        'ex_membership_period_no_overlap','ex_class_session_trainer_no_overlap','ex_class_session_room_no_overlap','uq_member_email',
        'uq_plan_price_plan_effective_from','uq_booking_legacy_booking_id','uq_member_note_supersedes']) x
    WHERE NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = x);
    SELECT coalesce(v_missing || ', ', '') || coalesce(string_agg(x, ', '), '') INTO v_missing FROM unnest(ARRAY[
        'uq_staff_single_system_row','uq_class_type_name_ci','uq_booking_one_active_per_member_session',
        'ix_booking_session_status','ix_booking_member_booked_at','ix_class_session_starts_at','ix_audit_log_entity_record','uq_room_name_ci']) x
    WHERE NOT EXISTS (SELECT 1 FROM pg_indexes WHERE indexname = x);
    IF v_missing <> '' THEN RAISE EXCEPTION 'FAIL S4: missing %', v_missing; END IF;
    RAISE NOTICE 'PASS S4: 3 exclusion constraints, unique rules and the 4 Activity 6 indexes exist';

    -- S5 constraints active (validated)
    SELECT count(*) INTO n FROM pg_constraint
    WHERE connamespace IN ('akoma'::regnamespace, 'akoma_private'::regnamespace) AND NOT convalidated;
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL S5: % constraints not validated', n; END IF;
    SELECT count(*) INTO n FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace ns ON ns.oid = c.relnamespace
    WHERE ns.nspname IN ('akoma','akoma_private') AND NOT t.tgisinternal AND t.tgenabled = 'D';
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL S5: % triggers disabled', n; END IF;
    RAISE NOTICE 'PASS S5: every constraint validated, no trigger disabled';

    -- S6 triggers present
    SELECT count(*) INTO n FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace ns ON ns.oid = c.relnamespace
    WHERE ns.nspname IN ('akoma','akoma_private') AND NOT t.tgisinternal;
    -- Phase 9 Activity 9: +8 triggers from the defect fixes (DEF-01: trainer availability + 2
    -- deactivation guards; DEF-02: 5 actor-accountability triggers). Was 24.
    -- Attendance improvement: +11 (2 audit, 2 delete guards, 5 rule triggers, 2 actor checks). Was 32.
    -- Review fixes (2026-12-12): +4 (room audit; room availability, room deactivation guard,
    -- member overlap on reschedule); member delete guard replaced, not added. Was 43.
    -- Evaluation issue 11 (2026-12-12): +1 rule trigger (anonymising erases the member's notes). Was 47.
    IF n <> 48 THEN RAISE EXCEPTION 'FAIL S6: % triggers (expected 48: 13 audit, 7 delete guards, 19 rule triggers, 7 actor checks, 2 audit-log guards)', n; END IF;
    RAISE NOTICE 'PASS S6: 48 triggers (13 audit, 7 delete guards, 19 rule triggers, 7 actor checks, 2 audit-log guards)';

    -- S7 roles, extension, time zone, system identity
    IF (SELECT count(*) FROM pg_roles WHERE rolname IN ('akoma_admin','akoma_app_role','akoma_notes_role') AND NOT rolcanlogin) <> 3 THEN
        RAISE EXCEPTION 'FAIL S7a: roles';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'btree_gist') THEN RAISE EXCEPTION 'FAIL S7b: btree_gist'; END IF;
    IF current_setting('TimeZone') <> 'Africa/Accra' THEN RAISE EXCEPTION 'FAIL S7c: TimeZone is %', current_setting('TimeZone'); END IF;
    IF (SELECT count(*) FROM akoma.staff WHERE role = 'system') <> 1 THEN RAISE EXCEPTION 'FAIL S7d: system row'; END IF;
    RAISE NOTICE 'PASS S7: 3 NOLOGIN roles, btree_gist, database time zone Africa/Accra, exactly one system identity';

    -- S8 privileges: app role has no DELETE except on class_session (D-01) and
    -- member (AMB-47, 2026-12-12), both guarded by a trigger, no TRUNCATE, staff/trainer read-only (D-03), no write on
    -- audit, no notes or legacy
    SELECT count(*) INTO n FROM information_schema.role_table_grants
    WHERE grantee = 'akoma_app_role'
      AND ((privilege_type = 'DELETE' AND table_name NOT IN ('class_session', 'member'))
           OR privilege_type = 'TRUNCATE'
           OR (table_name IN ('audit_log', 'staff', 'trainer') AND privilege_type <> 'SELECT')
           OR table_schema IN ('akoma_private','legacy'));
    IF n <> 0 THEN RAISE EXCEPTION 'FAIL S8: % unwanted grants to akoma_app_role', n; END IF;
    RAISE NOTICE 'PASS S8: akoma_app_role DELETE only on class_session and member (trigger-guarded), no TRUNCATE, read-only staff/trainer/audit, no notes or legacy access';
END
$$;

-- Evidence listing
SELECT n.nspname || '.' || c.relname AS table_name,
       count(*) FILTER (WHERE k.contype = 'p') AS pk, count(*) FILTER (WHERE k.contype = 'f') AS fks,
       count(*) FILTER (WHERE k.contype = 'u') AS uniques, count(*) FILTER (WHERE k.contype = 'c') AS checks,
       count(*) FILTER (WHERE k.contype = 'x') AS excludes
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace LEFT JOIN pg_constraint k ON k.conrelid = c.oid
WHERE n.nspname IN ('akoma','akoma_private','legacy') AND c.relkind = 'r'
GROUP BY 1 ORDER BY 1;

ROLLBACK;
