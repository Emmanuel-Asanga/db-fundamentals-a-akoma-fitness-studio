-- =====================================================================
-- 09_class_session.sql
-- One scheduled occurrence of a class, in person or virtual (FR-08, FR-09).
-- Exists with or without bookings (BQ1). Once it is history (booked, started
-- or cancelled) it is cancelled, never deleted (SCH-05); only a session created
-- by mistake (scheduled, not started, never booked) may be deleted (D-01, 16_*).
-- Referenced by: booking. References room (optional, in person only, 08a).
-- Planned for Activity 4: capacity may not be lowered below active
-- bookings (CAP-06) - needs a lock + count, not a CHECK.
-- =====================================================================
BEGIN;

CREATE TABLE akoma.class_session (
    session_id             bigint      GENERATED ALWAYS AS IDENTITY,
    class_type_id          bigint      NOT NULL,
    trainer_id             bigint      NOT NULL,
    starts_at              timestamptz NOT NULL,
    ends_at                timestamptz NOT NULL,
    capacity               integer     NOT NULL,
    delivery_mode          text        NOT NULL,          -- no default on purpose (Q4)
    join_details           text,                          -- virtual only
    status                 text        NOT NULL DEFAULT 'scheduled',
    cancelled_at           timestamptz,
    cancelled_by_staff_id  bigint,
    created_by_staff_id    bigint      NOT NULL,
    created_at             timestamptz NOT NULL DEFAULT now(),
    room_id                bigint,                        -- in person only, optional (AMB-01)

    CONSTRAINT pk_class_session PRIMARY KEY (session_id),

    CONSTRAINT ck_class_session_ends_after_starts CHECK (ends_at > starts_at),          -- SCH-03
    CONSTRAINT ck_class_session_capacity_positive CHECK (capacity >= 1),                -- CAP-05
    CONSTRAINT ck_class_session_delivery_mode     CHECK (delivery_mode IN ('in_person', 'virtual')),
    CONSTRAINT ck_class_session_join_details_not_blank CHECK (btrim(join_details) <> ''),
    -- VIR-04: virtual  => join details present; in person => absent.
    CONSTRAINT ck_class_session_join_details_match_mode
        CHECK ((delivery_mode = 'virtual') = (join_details IS NOT NULL)),
    CONSTRAINT ck_class_session_status CHECK (status IN ('scheduled', 'cancelled')),
    -- Status and cancellation columns always agree (MODEL sec. 12.3, controlled redundancy).
    CONSTRAINT ck_class_session_cancellation_consistent CHECK (
           (status = 'scheduled' AND cancelled_at IS NULL     AND cancelled_by_staff_id IS NULL)
        OR (status = 'cancelled' AND cancelled_at IS NOT NULL AND cancelled_by_staff_id IS NOT NULL)
    ),

    -- SCH-02 ("tutor booked twice" in the rubric): a trainer never leads two
    -- overlapping SCHEDULED sessions, in any delivery mode. Half-open '[)' so
    -- 07:00-08:00 and 08:00-09:00 are allowed back to back. Cancelled sessions
    -- are ignored (WHERE), so cancelling frees the slot.
    CONSTRAINT ex_class_session_trainer_no_overlap
        EXCLUDE USING gist (
            trainer_id WITH =,
            tstzrange(starts_at, ends_at, '[)') WITH &&
        ) WHERE (status = 'scheduled'),

    -- AMB-01 ("room booked twice" in the rubric): a room never holds two
    -- overlapping SCHEDULED sessions. Same shape as the trainer rule. A session
    -- with no room recorded (NULL) never conflicts: NULL = NULL is not true.
    CONSTRAINT ex_class_session_room_no_overlap
        EXCLUDE USING gist (
            room_id WITH =,
            tstzrange(starts_at, ends_at, '[)') WITH &&
        ) WHERE (status = 'scheduled'),
    -- A virtual class is joined online, so it has no room.
    CONSTRAINT ck_class_session_room_only_in_person
        CHECK (room_id IS NULL OR delivery_mode = 'in_person'),

    -- RESTRICT throughout: past sessions must keep their type and trainer (BQ1, BQ2)
    -- and "who created/cancelled it" must stay answerable.
    CONSTRAINT fk_class_session_class_type FOREIGN KEY (class_type_id)
        REFERENCES akoma.class_type (class_type_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_class_session_trainer FOREIGN KEY (trainer_id)
        REFERENCES akoma.trainer (trainer_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_class_session_cancelled_by FOREIGN KEY (cancelled_by_staff_id)
        REFERENCES akoma.staff (staff_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_class_session_created_by FOREIGN KEY (created_by_staff_id)
        REFERENCES akoma.staff (staff_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    -- A room that has held sessions is part of their history: deactivate it.
    CONSTRAINT fk_class_session_room FOREIGN KEY (room_id)
        REFERENCES akoma.room (room_id) ON DELETE RESTRICT ON UPDATE RESTRICT
);

COMMENT ON TABLE  akoma.class_session IS 'Scheduled class occurrences (in person or virtual). History is cancelled, never deleted; only a never-booked future session created by mistake may be deleted (D-01).';
COMMENT ON COLUMN akoma.class_session.capacity IS 'Places for THIS session (may differ from class_type.default_capacity).';
COMMENT ON COLUMN akoma.class_session.join_details IS 'Link/platform/access code. Required when virtual, must be NULL when in person.';
COMMENT ON COLUMN akoma.class_session.room_id IS 'Room of an in-person session; NULL = not recorded (all migrated sessions) or virtual. A room is never booked twice.';

COMMIT;
