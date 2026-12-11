-- =====================================================================
-- 06_member_notes.sql - one note per member who has a non-empty note
-- (the CSV repeats it on every booking row). Empty = nothing to note (A8).
-- Categories (AMB-37, decided 2026-12-11; borderline counts as health).
-- An unrecognised note gets category NULL -> NOT NULL error -> load stops,
-- so a new note can never slip in unclassified.
-- =====================================================================
SELECT akoma.set_actor_staff(staff_id) FROM akoma.staff WHERE role = 'system';

INSERT INTO akoma_private.member_note (member_id, category, content, written_by_staff_id)
SELECT m.member_id,
       CASE n.content
           WHEN 'Knee injury, avoid high-impact moves'           THEN 'health'
           WHEN 'Asthma, keep inhaler nearby'                    THEN 'health'
           WHEN 'Pregnant, cleared by doctor for gentle classes' THEN 'health'
           WHEN 'Wants to lose 5 kg'                             THEN 'health'   -- borderline -> health
           WHEN 'Training for a 10k in April'                    THEN 'goal'
           WHEN 'Prefers morning classes'                        THEN 'preference'
       END,
       n.content,
       akoma.current_actor_staff_id()
FROM  (SELECT DISTINCT lower(btrim(member_email)) AS email, btrim(member_notes) AS content
       FROM   legacy.class_bookings
       WHERE  btrim(coalesce(member_notes, '')) <> '') n
JOIN   akoma.member m ON m.email = n.email
ORDER  BY m.member_id;
