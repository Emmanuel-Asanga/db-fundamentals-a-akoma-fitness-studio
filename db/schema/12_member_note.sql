-- =====================================================================
-- 12_member_note.sql
-- Free-form notes about a member: injuries, preferences, goals (FR-18).
-- Stored relationally in the restricted schema akoma_private (MODEL sec. 11).
-- Append-only: a correction is a NEW note that supersedes the old one.
-- The one exception to "never delete": retention may remove a member's
-- notes after they leave, or on anonymisation (NOTE-05, AMB-26).
-- =====================================================================
BEGIN;

CREATE TABLE akoma_private.member_note (
    note_id              bigint      GENERATED ALWAYS AS IDENTITY,
    member_id            bigint      NOT NULL,
    category             text        NOT NULL,
    content              text        NOT NULL,   -- AMB-12: no note = no row, never an empty note
    written_by_staff_id  bigint      NOT NULL,
    written_at           timestamptz NOT NULL DEFAULT now(),
    supersedes_note_id   bigint,                 -- the earlier note this one corrects

    CONSTRAINT pk_member_note PRIMARY KEY (note_id),

    -- Category is meant to decide who may read a note (health most restricted, AMB-37).
    -- Not enforced yet: one notes role sees every category (AMB-25 open, DESIGN_RATIONALE 9.4).
    CONSTRAINT ck_member_note_category CHECK (category IN ('health', 'preference', 'goal')),
    CONSTRAINT ck_member_note_content_not_blank CHECK (btrim(content) <> ''),
    CONSTRAINT ck_member_note_not_self_superseding CHECK (supersedes_note_id <> note_id),

    -- A note is superseded at most once, so the correction chain never forks.
    CONSTRAINT uq_member_note_supersedes UNIQUE (supersedes_note_id),
    -- Target for the composite FK below (note_id is already unique on its own;
    -- this pair just lets another row reference "note N of member M").
    CONSTRAINT uq_member_note_member_note UNIQUE (member_id, note_id),

    CONSTRAINT fk_member_note_member FOREIGN KEY (member_id)
        REFERENCES akoma.member (member_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_member_note_written_by FOREIGN KEY (written_by_staff_id)
        REFERENCES akoma.staff (staff_id) ON DELETE RESTRICT ON UPDATE RESTRICT,

    -- A correction may only supersede a note of the SAME member: the pair
    -- (member_id, supersedes_note_id) must exist as (member_id, note_id).
    -- If supersedes_note_id is NULL the FK is not checked (MATCH SIMPLE).
    -- ON DELETE NO ACTION (not RESTRICT) on purpose: deleting one superseded
    -- note alone is still refused, but NO ACTION is checked at the END of the
    -- statement, so a retention job can delete a member's whole chain in one
    -- DELETE. RESTRICT checks row by row and would refuse that.
    CONSTRAINT fk_member_note_supersedes_same_member
        FOREIGN KEY (member_id, supersedes_note_id)
        REFERENCES akoma_private.member_note (member_id, note_id)
        ON DELETE NO ACTION ON UPDATE RESTRICT
);

COMMENT ON TABLE  akoma_private.member_note IS 'Member notes (may contain health data). Append-only; corrections supersede. Restricted schema.';
COMMENT ON COLUMN akoma_private.member_note.supersedes_note_id IS 'Earlier note of the same member that this note corrects.';

COMMIT;
