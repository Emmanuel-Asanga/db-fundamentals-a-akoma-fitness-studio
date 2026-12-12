-- =====================================================================
-- Phase 9 · Activity 8 · member-notes privacy and remaining edge cases
-- db/tests/system/08_notes_and_edges.sql           (akoma_verify only)
--
-- N-xx  MODEL §11 / NOTE-01..05 / NFR-20: notes live in PostgreSQL in a
--       restricted schema; only akoma_notes_role may read or write them;
--       append-only (a correction is a new note); retention may delete a
--       whole correction chain.
-- E-xx  Edge cases from the Phase 9 brief not already covered by
--       Activities 2-7: empty strings vs NULL, Unicode, very long text,
--       caller-supplied cancellation time (OBS-16).
-- Roles are switched with SET LOCAL ROLE inside a savepoint (undone).
-- =====================================================================
\set ON_ERROR_STOP 1
\ir ../system/_harness.sql

DO $$
DECLARE v bigint;
BEGIN
    PERFORM akoma.set_actor_staff((SELECT staff_id FROM akoma.staff WHERE role = 'system'));
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9N Manager', 'manager') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('mgr', v);
    PERFORM akoma.set_actor_staff(v);
    INSERT INTO akoma.staff (full_name, role) VALUES ('P9N Trainer', 'general') RETURNING staff_id INTO v; PERFORM pg_temp.set_id('tr', v);
    INSERT INTO akoma.trainer (trainer_id) VALUES (v);
    INSERT INTO akoma.class_type (name) VALUES ('P9N Type') RETURNING class_type_id INTO v; PERFORM pg_temp.set_id('type', v);
    INSERT INTO akoma.member (full_name, email) VALUES ('P9N Member', 'p9n.m1@verify.test') RETURNING member_id INTO v; PERFORM pg_temp.set_id('m1', v);
    INSERT INTO akoma.membership_period (member_id, plan_id, start_date, recorded_by_staff_id)   -- PLN-09 (AK012)
    VALUES (v, (SELECT plan_id FROM akoma.membership_plan WHERE plan_code = 'PAY_AS_YOU_GO'), current_date, pg_temp.id('mgr'));
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id)
    VALUES (pg_temp.id('m1'), 'health', 'P9N knee injury', pg_temp.id('mgr')) RETURNING note_id INTO v; PERFORM pg_temp.set_id('n1', v);
    INSERT INTO akoma.class_session (class_type_id, trainer_id, starts_at, ends_at, capacity, delivery_mode, created_by_staff_id, room_id)
    VALUES (pg_temp.id('type'), pg_temp.id('tr'), now() + interval '14 days', now() + interval '14 days 1 hour', 5, 'in_person', pg_temp.id('mgr'), pg_temp.room())
    RETURNING session_id INTO v; PERFORM pg_temp.set_id('s1', v);
    INSERT INTO akoma.booking (member_id, session_id, booked_by_staff_id) VALUES (pg_temp.id('m1'), pg_temp.id('s1'), pg_temp.id('mgr'))
    RETURNING booking_id INTO v; PERFORM pg_temp.set_id('b1', v);
END $$;

-- =====================================================================
-- N  Member notes (VR-32)
-- =====================================================================
DO $$ BEGIN
    PERFORM pg_temp.t_eq('N-01', 'VR-32, NFR-20', 'Notes are in their own schema; the app role has no USAGE on it',
        (SELECT n.nspname || ' / app usage=' || has_schema_privilege('akoma_app_role', n.nspname, 'USAGE')
                || ' / notes usage=' || has_schema_privilege('akoma_notes_role', n.nspname, 'USAGE')
           FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE c.relname = 'member_note'),
        'akoma_private / app usage=false / notes usage=true');
    PERFORM pg_temp.t_err('N-02', 'VR-32, NFR-20', 'App role (Java login) READS notes',
        'SET LOCAL ROLE akoma_app_role; SELECT count(*) FROM akoma_private.member_note', '42501');
    PERFORM pg_temp.t_err('N-03', 'VR-32, NFR-20', 'App role WRITES a note',
        format($q$SET LOCAL ROLE akoma_app_role; INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (%s, 'goal', 'x', %s)$q$,
               pg_temp.id('m1'), pg_temp.id('mgr')), '42501');
    PERFORM pg_temp.t_ok('N-04', 'VR-32, FR-18', 'Notes role writes a note (with an actor) and reads it back',
        format($q$SET LOCAL ROLE akoma_notes_role; SELECT akoma.set_actor_staff(%1$s);
                  INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (%2$s, 'preference', 'P9N mornings', %1$s);
                  DO $d$ BEGIN IF (SELECT count(*) FROM akoma_private.member_note WHERE content = 'P9N mornings') <> 1 THEN RAISE EXCEPTION 'not readable'; END IF; END $d$ $q$,
               pg_temp.id('mgr'), pg_temp.id('m1')), false);
    PERFORM pg_temp.t_err('N-05', 'VR-32, NOTE-03', 'Notes role EDITS a note (no UPDATE privilege)',
        format('SET LOCAL ROLE akoma_notes_role; UPDATE akoma_private.member_note SET content = %L WHERE note_id = %s', 'edited', pg_temp.id('n1')), '42501');
    PERFORM pg_temp.t_err('N-06', 'VR-32, NOTE-03', 'Even the database owner cannot edit a note (append-only trigger)',
        format('UPDATE akoma_private.member_note SET content = %L WHERE note_id = %s', 'edited', pg_temp.id('n1')), 'AK006');
    PERFORM pg_temp.t_ok('N-07', 'VR-32, NOTE-03', 'A correction is a NEW note that supersedes the old one; both stay readable',
        format($q$SET LOCAL ROLE akoma_notes_role; SELECT akoma.set_actor_staff(%1$s);
                  INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id) VALUES (%2$s, 'health', 'P9N cleared for HIIT', %1$s, %3$s);
                  DO $d$ BEGIN IF (SELECT count(*) FROM akoma_private.member_note WHERE content IN ('P9N knee injury', 'P9N cleared for HIIT')) <> 2 THEN RAISE EXCEPTION 'chain incomplete'; END IF; END $d$ $q$,
               pg_temp.id('mgr'), pg_temp.id('m1'), pg_temp.id('n1')), false);
    PERFORM pg_temp.t_err('N-08', 'VR-32, NOTE-05', 'Retention deleting only the OLD note of a chain is refused (correction chain kept)',
        format($q$SET LOCAL ROLE akoma_notes_role; SELECT akoma.set_actor_staff(%1$s);
                  INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id) VALUES (%2$s, 'health', 'P9N correction', %1$s, %3$s);
                  DELETE FROM akoma_private.member_note WHERE note_id = %3$s$q$,
               pg_temp.id('mgr'), pg_temp.id('m1'), pg_temp.id('n1')), '23503');
    PERFORM pg_temp.t_ok('N-09', 'VR-32, NOTE-05', 'Retention deletes a member''s whole note chain in one statement (notes role)',
        format($q$SET LOCAL ROLE akoma_notes_role; SELECT akoma.set_actor_staff(%1$s);
                  INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id) VALUES (%2$s, 'health', 'P9N correction 2', %1$s, %3$s);
                  DELETE FROM akoma_private.member_note WHERE member_id = %2$s$q$,
               pg_temp.id('mgr'), pg_temp.id('m1'), pg_temp.id('n1')), false);
    PERFORM pg_temp.t_eq('N-10', 'VR-32, NOTE-04', 'Audit rows for notes carry who/when only (no content) - checked across every note audit row',
        (SELECT count(*) FILTER (WHERE old_values IS NOT NULL OR new_values IS NOT NULL) || ' with values / ' || count(*) || ' note audit rows'
           FROM akoma.audit_log WHERE entity_name = 'member_note'),
        '0 with values / ' || (SELECT count(*) FROM akoma.audit_log WHERE entity_name = 'member_note') || ' note audit rows');
END $$;

-- =====================================================================
-- E  Edge cases not covered elsewhere
-- =====================================================================
DO $$
DECLARE v_name text := 'Ámà Dàrkó-Ɔwusu 👍 (测试)'; v_back text; v_len int;
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
    -- empty strings are not silently accepted where NULL is the "no value" marker
    PERFORM pg_temp.t_err('E-01', 'VR-06, VR-08', 'Empty string as phone (optional: NULL means "none", '''' is refused)',
        $q$INSERT INTO akoma.member (full_name, email, phone) VALUES ('P9N E', 'p9n.e1@verify.test', '')$q$, '23514', 'ck_member_phone_format');
    PERFORM pg_temp.t_err('E-02', 'VR-06, VR-08', 'Empty string as e-mail',
        $q$INSERT INTO akoma.member (full_name, email) VALUES ('P9N E', '')$q$, '23514');
    PERFORM pg_temp.t_err('E-03', 'VR-08', 'Empty string as class-type description',
        $q$INSERT INTO akoma.class_type (name, description) VALUES ('P9N Empty desc', '')$q$, '23514', 'ck_class_type_description_not_blank');
    PERFORM pg_temp.t_ok('E-04', 'VR-06', 'VALID: NULL for every optional member column (phone)',
        $q$INSERT INTO akoma.member (full_name, email, phone) VALUES ('P9N Null phone', 'p9n.e4@verify.test', NULL)$q$);
    -- Unicode round trip
    INSERT INTO akoma.member (full_name, email) VALUES (v_name, 'p9n.unicode@verify.test') RETURNING full_name INTO v_back;
    PERFORM pg_temp.t_eq('E-05', 'VR-43', 'Unicode name (accents, Ghanaian letter Ɔ, emoji, CJK) stored and read back unchanged',
        (v_back = v_name)::text || ' / ' || length(v_back) || ' chars', 'true / ' || length(v_name) || ' chars');
    -- very long text: upper bound decided 2026-12-12 (200 characters)
    PERFORM pg_temp.t_err('E-06', 'VR-08', 'A 10,000-character member name (limit decided: 200)',
        $q$INSERT INTO akoma.member (full_name, email) VALUES (repeat('A', 10000), 'p9n.long@verify.test')$q$, '23514', 'ck_member_full_name_length');
    PERFORM pg_temp.t_ok ('E-06b', 'VR-08 control', 'CONTROL: a name of exactly 200 characters is accepted',
        $q$INSERT INTO akoma.member (full_name, email) VALUES (repeat('A', 200), 'p9n.long200@verify.test')$q$);
    PERFORM pg_temp.t_err('E-06c', 'VR-08', 'A staff name of 201 characters',
        $q$INSERT INTO akoma.staff (full_name, role) VALUES (repeat('B', 201), 'front_desk')$q$, '23514', 'ck_staff_full_name_length');
END $$;

-- OBS-16: the cancellation time is supplied by the caller (booked_at is stamped by the database)
SELECT pg_sleep(2) \gset
DO $$
DECLARE v_booked timestamptz; v_cancelled timestamptz; v_audit timestamptz; v_out text;
BEGIN
    SELECT booked_at INTO v_booked FROM akoma.booking WHERE booking_id = pg_temp.id('b1');
    BEGIN
        PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
        UPDATE akoma.booking SET status = 'cancelled', cancelled_at = v_booked + interval '1 second', cancelled_by_staff_id = pg_temp.id('mgr')
         WHERE booking_id = pg_temp.id('b1');
        SELECT cancelled_at INTO v_cancelled FROM akoma.booking WHERE booking_id = pg_temp.id('b1');
        SELECT changed_at INTO v_audit FROM akoma.audit_log WHERE entity_name = 'booking' AND record_id = pg_temp.id('b1') AND action = 'update' ORDER BY audit_id DESC LIMIT 1;
        -- Activity 9 (OBS-16 decision: the database stamps cancelled_at): record what was STORED.
        v_out := CASE WHEN v_cancelled = now() THEN 'stamped: stored cancelled_at = transaction time (supplied value ignored)'
                      ELSE 'ACCEPTED as supplied: booking.cancelled_at = booked_at + 1 s, i.e. ' || round(extract(epoch FROM v_audit - v_cancelled)::numeric, 1)
                           || ' s BEFORE the real cancellation' END;
        RAISE EXCEPTION USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
              WHEN OTHERS THEN v_out := 'refused [' || SQLSTATE || '] ' || SQLERRM;
    END;
    PERFORM pg_temp.rec('E-07', 'VR-24, BKG-07, OBS-16', 'Cancellation recorded with a BACK-DATED cancelled_at (caller-supplied)',
                        'stamped by the database (owner decision 2026-12-11)', v_out, CASE WHEN v_out LIKE 'stamped%' THEN 'PASS' ELSE 'FAIL' END);
    BEGIN
        PERFORM akoma.set_actor_staff(pg_temp.id('mgr'));
        UPDATE akoma.booking SET status = 'cancelled', cancelled_at = now() + interval '1 day', cancelled_by_staff_id = pg_temp.id('mgr')
         WHERE booking_id = pg_temp.id('b1');
        SELECT cancelled_at INTO v_cancelled FROM akoma.booking WHERE booking_id = pg_temp.id('b1');
        v_out := CASE WHEN v_cancelled = now() THEN 'stamped: stored cancelled_at = transaction time (supplied value ignored)'
                      ELSE 'ACCEPTED as supplied: cancellation dated ' || v_cancelled::text END;
        RAISE EXCEPTION USING ERRCODE = 'P9ACC';
    EXCEPTION WHEN SQLSTATE 'P9ACC' THEN NULL;
              WHEN OTHERS THEN v_out := 'refused [' || SQLSTATE || '] ' || SQLERRM;
    END;
    PERFORM pg_temp.rec('E-08', 'VR-24, OBS-16', 'Cancellation recorded with a FUTURE cancelled_at',
                        'stamped by the database (owner decision 2026-12-11)', v_out, CASE WHEN v_out LIKE 'stamped%' THEN 'PASS' ELSE 'FAIL' END);
END $$;

\ir ../system/_report.sql
