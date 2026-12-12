-- =====================================================================
-- 08a_room.sql   (added 2026-12-12, MODEL.md AMB-01 and section 17)
-- A physical space where in-person classes are held.
-- The rule this exists for: a room is never booked twice. That rule lives
-- on class_session (ex_class_session_room_no_overlap, 09_class_session.sql),
-- the same way the trainer rule does.
-- Rooms are deactivated, never deleted once used (fk_class_session_room is
-- RESTRICT). Activity rules: 16_history_rules.sql (AK010).
-- Referenced by: class_session (optional, in person only).
-- =====================================================================
BEGIN;

CREATE TABLE akoma.room (
    room_id    bigint  GENERATED ALWAYS AS IDENTITY,
    name       text    NOT NULL,
    is_active  boolean NOT NULL DEFAULT true,

    CONSTRAINT pk_room PRIMARY KEY (room_id),
    CONSTRAINT ck_room_name_not_blank CHECK (btrim(name) <> ''),
    CONSTRAINT ck_room_name_length    CHECK (char_length(name) <= 100)
);

-- "Studio A" and "studio a " are the same room.
CREATE UNIQUE INDEX uq_room_name_ci ON akoma.room (lower(btrim(name)));

COMMENT ON TABLE  akoma.room IS 'Rooms where in-person classes are held. Deactivated, never deleted once used (AMB-01).';
COMMENT ON COLUMN akoma.room.is_active IS 'False when the room is no longer used. A scheduled session cannot be given an inactive room (AK010).';

COMMIT;
