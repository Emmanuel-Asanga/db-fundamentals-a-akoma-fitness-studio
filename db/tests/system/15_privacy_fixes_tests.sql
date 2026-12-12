-- =====================================================================
-- db/tests/system/15_privacy_fixes_tests.sql       (akoma_verify only)
-- Tests for the privacy and audit fixes of the 2026-12-12 evaluation
-- (DESIGN_RATIONALE 9.5):
--
--   ER-*   erasure: anonymising a member deletes all their notes in the
--          same transaction, audited without content (AMB-26, issue 11)
--   AL-*   audit login: every audit_log row records the database login
--          (session_user) next to the named actor (issue 10)
--   LG-*   legacy copy: after the import the raw CSV copy holds no member
--          names, e-mails, phones or notes; the rest is kept (issue 9)
--
-- Needs the seeded build (run_seed.sql). Probes through the application
-- role run in a savepoint and are undone unless kept on purpose; fixture
-- rows are named P15 ... and stay in the throw-away akoma_verify, which the
-- runner drops.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir ../system/_harness.sql
\set ON_ERROR_STOP 0

DO $$
BEGIN
    PERFORM pg_temp.set_id('desk', (SELECT staff_id FROM akoma.staff WHERE full_name = 'Esi (front desk)'));
END $$;

-- ================================================================ erasure
-- Fixture: P15 Noted has a note and a correction of it (a chain of two);
-- P15 Other and P15 NoActor have one note each; P15 Plain has none.
DO $$
DECLARE v bigint; n bigint;
BEGIN
    PERFORM akoma.set_actor_staff(pg_temp.id('desk'));
    INSERT INTO akoma.member (full_name, email) VALUES ('P15 Noted', 'p15.noted@verify.test') RETURNING member_id INTO v;
    PERFORM pg_temp.set_id('mNoted', v);
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id)
    VALUES (v, 'health', 'P15 knee injury', pg_temp.id('desk')) RETURNING note_id INTO n;
    PERFORM pg_temp.set_id('nFirst', n);
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id, supersedes_note_id)
    VALUES (v, 'health', 'P15 knee injury, healed', pg_temp.id('desk'), n) RETURNING note_id INTO n;
    PERFORM pg_temp.set_id('nCorrection', n);
    INSERT INTO akoma.member (full_name, email) VALUES ('P15 Other', 'p15.other@verify.test') RETURNING member_id INTO v;
    PERFORM pg_temp.set_id('mOther', v);
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (v, 'goal', 'P15 run 5 km', pg_temp.id('desk'));
    INSERT INTO akoma.member (full_name, email) VALUES ('P15 NoActor', 'p15.noactor@verify.test') RETURNING member_id INTO v;
    PERFORM pg_temp.set_id('mNoActor', v);
    INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id) VALUES (v, 'preference', 'P15 mornings', pg_temp.id('desk'));
    INSERT INTO akoma.member (full_name, email) VALUES ('P15 Plain', 'p15.plain@verify.test') RETURNING member_id INTO v;
    PERFORM pg_temp.set_id('mPlain', v);
END $$;

-- ER-a: the application anonymises P15 Noted exactly as JdbcMemberDao.anonymise() does (kept)
DO $$
BEGIN
    PERFORM pg_temp.t_ok('ER-a', 'AMB-26', 'App anonymises a member who has a note and a correction of it',
        'SET LOCAL ROLE akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); '
        || 'UPDATE akoma.member SET full_name = ''Anonymised member'', email = NULL, phone = NULL, status = ''anonymised'' '
        || 'WHERE member_id = ' || pg_temp.id('mNoted') || '; RESET ROLE', true);   -- RESET: the harness records as the owner
END $$;

DO $$
BEGIN
    PERFORM pg_temp.t_eq('ER-b', 'AMB-26', 'Both notes of the anonymised member are gone (the whole correction chain)',
        (SELECT count(*)::text FROM akoma_private.member_note WHERE member_id = pg_temp.id('mNoted')), '0');
    PERFORM pg_temp.t_eq('ER-c', 'AMB-26', 'Another member''s note is untouched',
        (SELECT count(*)::text FROM akoma_private.member_note WHERE member_id = pg_temp.id('mOther')), '1');
    PERFORM pg_temp.t_eq('ER-d', 'AMB-26, NOTE-04, AUD-01', 'Each deletion is audited: who, and no content',
        (SELECT count(*) || ' delete rows, by ' || min(changed_by_staff_id) || ', content kept: '
                || bool_or(old_values IS NOT NULL OR new_values IS NOT NULL)
           FROM akoma.audit_log
          WHERE entity_name = 'member_note' AND action = 'delete'
            AND record_id IN (pg_temp.id('nFirst'), pg_temp.id('nCorrection'))),
        '2 delete rows, by ' || pg_temp.id('desk') || ', content kept: false');
    PERFORM pg_temp.t_eq('ER-e', 'AMB-26', 'The member row is kept, anonymised (history stays)',
        (SELECT status || ' / ' || full_name || ' / email ' || coalesce(email, 'NULL') FROM akoma.member WHERE member_id = pg_temp.id('mNoted')),
        'anonymised / Anonymised member / email NULL');
END $$;

DO $$
DECLARE
    app text := 'SET LOCAL ROLE akoma_app_role; ';
BEGIN
    PERFORM pg_temp.t_err('ER-f', 'AUD-08, AMB-26', 'Anonymising with no identifiable actor is refused, so no note is deleted unaudited',
        app || 'UPDATE akoma.member SET full_name = ''Anonymised member'', email = NULL, phone = NULL, status = ''anonymised'' '
            || 'WHERE member_id = ' || pg_temp.id('mNoActor'), 'AK008');
    PERFORM pg_temp.t_eq('ER-g', 'AMB-26', 'After the refused anonymisation the note is still there',
        (SELECT count(*)::text FROM akoma_private.member_note WHERE member_id = pg_temp.id('mNoActor')), '1');
    PERFORM pg_temp.t_err('ER-h', 'NOTE-02', 'The application still cannot delete notes directly',
        app || 'SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); '
            || 'DELETE FROM akoma_private.member_note WHERE member_id = ' || pg_temp.id('mOther'), '42501');
    PERFORM pg_temp.t_ok('ER-i', 'AMB-26', 'Anonymising a member with no notes still works',
        app || 'SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); '
            || 'UPDATE akoma.member SET full_name = ''Anonymised member'', email = NULL, phone = NULL, status = ''anonymised'' '
            || 'WHERE member_id = ' || pg_temp.id('mPlain'));
END $$;

-- ================================================================ audit login
-- SET ROLE keeps the login (session_user); SET SESSION AUTHORIZATION, run
-- here as the superuser, changes it, which stands in for a second
-- connection under another login without needing a password.
DO $$
BEGIN
    PERFORM pg_temp.t_eq('AL-a', 'AUD-01', 'audit_log.session_login: text, nullable, default session_user',
        (SELECT data_type || ' / nullable ' || is_nullable || ' / default ' || column_default
           FROM information_schema.columns
          WHERE table_schema = 'akoma' AND table_name = 'audit_log' AND column_name = 'session_login'),
        'text / nullable YES / default SESSION_USER');
    PERFORM pg_temp.t_eq('AL-b', 'AUD-01', 'The erasure audit rows of ER-d record the login of the session (SET ROLE does not hide it)',
        (SELECT count(*) || ' rows, login ' || string_agg(DISTINCT coalesce(session_login, 'NULL'), ',')
           FROM akoma.audit_log
          WHERE entity_name = 'member_note' AND action = 'delete'
            AND record_id IN (pg_temp.id('nFirst'), pg_temp.id('nCorrection'))),
        '2 rows, login ' || session_user);
END $$;

-- AL-c: a change made under another login records THAT login (kept)
DO $$
BEGIN
    PERFORM pg_temp.t_ok('AL-c', 'AUD-01', 'Under login akoma_app_role the app adds a member',
        'SET LOCAL SESSION AUTHORIZATION akoma_app_role; SELECT akoma.set_actor_staff(' || pg_temp.id('desk') || '); '
        || 'INSERT INTO akoma.member (full_name, email) VALUES (''P15 Login'', ''p15.login@verify.test''); '
        || 'RESET SESSION AUTHORIZATION', true);   -- RESET: the harness records as the owner
END $$;

DO $$
DECLARE
    app text := 'SET LOCAL ROLE akoma_app_role; ';
BEGIN
    PERFORM pg_temp.t_eq('AL-d', 'AUD-01', 'Its audit row names the actor AND the login, which differ in kind',
        (SELECT 'staff ' || a.changed_by_staff_id || ', login ' || a.session_login
           FROM akoma.audit_log a JOIN akoma.member m ON m.member_id = a.record_id
          WHERE a.entity_name = 'member' AND a.action = 'insert' AND m.full_name = 'P15 Login'),
        'staff ' || pg_temp.id('desk') || ', login akoma_app_role');
    PERFORM pg_temp.t_err('AL-e', 'AUD-03', 'The application cannot write an audit row with a login of its choosing',
        app || 'INSERT INTO akoma.audit_log (entity_name, record_id, action, changed_by_staff_id, new_values, session_login) '
            || 'VALUES (''staff'', 1, ''insert'', ' || pg_temp.id('desk') || ', ''{}'', ''someone_else'')', '42501');
    PERFORM pg_temp.t_err('AL-f', 'AUD-03', 'The application cannot change the recorded login',
        app || 'UPDATE akoma.audit_log SET session_login = ''someone_else''', '42501');
END $$;

-- ================================================================ legacy copy
DO $$
BEGIN
    PERFORM pg_temp.t_eq('LG-a', 'AMB-26, D-04', 'legacy.class_bookings: rows kept, no name, e-mail, phone or note left',
        (SELECT count(*) || ' rows, ' || count(*) FILTER (WHERE member_name IS NOT NULL OR member_email IS NOT NULL
                                                          OR member_phone IS NOT NULL OR member_notes IS NOT NULL) || ' with personal data'
           FROM legacy.class_bookings), '95 rows, 0 with personal data');
    PERFORM pg_temp.t_eq('LG-b', 'AMB-26', 'legacy.plan_changes: rows kept, no e-mail left',
        (SELECT count(*) || ' rows, ' || count(member_email) || ' e-mails' FROM legacy.plan_changes), '3 rows, 0 e-mails');
    PERFORM pg_temp.t_eq('LG-c', 'DC-01', 'The evidence that is not personal is kept: booking ids, class, trainer, time; the import log',
        (SELECT count(DISTINCT booking_id) || ' ids, ' || count(class_name) || ' classes, ' || count(trainer) || ' trainers, '
                || count(class_datetime) || ' times, ' || (SELECT count(*) FROM legacy.booking_import_result) || ' import results'
           FROM legacy.class_bookings),
        '95 ids, 95 classes, 95 trainers, 95 times, 95 import results');
    PERFORM pg_temp.t_err('LG-d', 'NFR-05', 'The application still cannot read the legacy schema',
        'SET LOCAL ROLE akoma_app_role; SELECT count(*) FROM legacy.class_bookings', '42501');
END $$;

\ir ../system/_report.sql
