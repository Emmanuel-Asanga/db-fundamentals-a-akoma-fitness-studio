-- =====================================================================
-- 011_anonymise_erases_notes.sql  (one-off, for databases built before it)
-- AMB-26, evaluation issue 11 (2026-12-12): anonymising a member left their
-- notes (possibly health data) in akoma_private.member_note until a
-- notes-role user deleted them by hand.
-- The fix: an AFTER UPDATE trigger on akoma.member that, when a member
-- becomes anonymised, deletes all of that member's notes in the same
-- statement (SECURITY DEFINER, because the application role cannot touch
-- akoma_private). Each deletion is audited without content by the existing
-- trg_audit_member_note. Tested by db/tests/system/15_privacy_fixes_tests.sql
-- (ER-a ... ER-i).
-- A fresh build does NOT need this: db/schema/16_history_rules.sql already
-- contains the same function and trigger, copied here unchanged (checked by
-- db/tests/system/08_fingerprint.sql). No table, row or privilege changes;
-- notes of members who are ALREADY anonymised are not touched by this
-- script (see the read-only check below the COMMIT).
-- Needs 010_room_race_lock.sql to have been applied first.
-- Run once, as postgres, from the repository root:
--   psql -U postgres -d akoma -v ON_ERROR_STOP=1 -f db/dev_changes/011_anonymise_erases_notes.sql
-- One transaction: if anything fails, nothing is changed. Refuses to run twice.
-- =====================================================================
BEGIN;

DO $guard$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                   WHERE n.nspname = 'akoma' AND p.proname = 'trg_class_session_room_available'
                     AND p.prosrc LIKE '%pg_advisory_xact_lock_shared(2202%') THEN
        RAISE EXCEPTION 'Apply db/dev_changes/010_room_race_lock.sql to database % first', current_database();
    END IF;
    IF EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
               WHERE n.nspname = 'akoma' AND p.proname = 'trg_member_anonymise_erases_notes') THEN
        RAISE EXCEPTION '011_anonymise_erases_notes.sql has already been applied to database %', current_database();
    END IF;
END
$guard$;

-- ---------------- as in 16_history_rules.sql ----------------
-- ---------------- member: anonymising also erases the member's notes ----------------
-- AMB-26 (2026-12-12 review, issue 11): an erasure must not leave health notes
-- behind. When a member becomes anonymised, every note of that member is
-- deleted in the same statement, so both happen or neither does. One DELETE
-- removes whole correction chains (fk_member_note_supersedes_same_member is
-- NO ACTION, checked at the end of the statement). trg_audit_member_note
-- records each deletion with the acting staff member and no content.
-- SECURITY DEFINER: the application role cannot touch akoma_private. As a
-- trigger function it cannot be called directly, and it acts only on the row
-- being anonymised.
CREATE FUNCTION akoma.trg_member_anonymise_erases_notes()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, akoma, akoma_private
AS $$
BEGIN
    DELETE FROM akoma_private.member_note WHERE member_id = NEW.member_id;
    RETURN NULL;   -- AFTER trigger: return value ignored
END;
$$;

CREATE TRIGGER trg_member_anonymise_erases_notes
    AFTER UPDATE OF status ON akoma.member
    FOR EACH ROW
    WHEN (OLD.status IS DISTINCT FROM 'anonymised' AND NEW.status = 'anonymised')
    EXECUTE FUNCTION akoma.trg_member_anonymise_erases_notes();

COMMENT ON FUNCTION akoma.trg_member_anonymise_erases_notes() IS
    'AMB-26: anonymising a member deletes all their notes in the same transaction; each deletion is audited without content.';

COMMIT;

-- Read-only: members anonymised BEFORE this change who still have notes.
-- Their notes are not deleted by this script; a notes-role user decides.
SELECT m.member_id, count(n.note_id) AS notes_left
FROM akoma.member m JOIN akoma_private.member_note n USING (member_id)
WHERE m.status = 'anonymised'
GROUP BY m.member_id
ORDER BY m.member_id;
