-- =====================================================================
-- 10_booking.sql
-- A member holding a place in a class session (FR-10 to FR-14).
-- Resolves the many-to-many Member <-> Session as an EVENT with its own
-- time, actor and status. Never deleted (BKG-01).
--
-- This script creates the table and its single-row / uniqueness rules.
-- NOT yet enforced here (cannot be single-row constraints) - Activity 4:
--   * active bookings <= session capacity, also under concurrency (CAP-01/04)
--   * only into scheduled, not-yet-started sessions (AMB-36)
--   * status only booked -> cancelled; session_id never changes (CAP-07, BKG-06)
-- =====================================================================
BEGIN;

CREATE TABLE akoma.booking (
    booking_id              bigint      GENERATED ALWAYS AS IDENTITY,
    member_id               bigint      NOT NULL,              -- who holds the place
    session_id              bigint      NOT NULL,
    booked_at               timestamptz NOT NULL DEFAULT now(),
    booked_by_staff_id      bigint,                            -- front desk booked it ...
    booked_by_member_id     bigint,                            -- ... or the member did (AMB-30)
    status                  text        NOT NULL DEFAULT 'booked',
    cancelled_at            timestamptz,
    cancelled_by_staff_id   bigint,
    cancelled_by_member_id  bigint,
    legacy_booking_id       integer,                           -- CSV booking_id, migrated rows only

    CONSTRAINT pk_booking PRIMARY KEY (booking_id),
    CONSTRAINT uq_booking_legacy_booking_id UNIQUE (legacy_booking_id),
    CONSTRAINT ck_booking_legacy_booking_id_positive CHECK (legacy_booking_id > 0),

    CONSTRAINT ck_booking_status CHECK (status IN ('booked', 'cancelled')),

    -- Exactly one actor made the booking (AUD-08, AMB-29): staff OR member.
    CONSTRAINT ck_booking_exactly_one_booker
        CHECK (num_nonnulls(booked_by_staff_id, booked_by_member_id) = 1),
    -- A member acting online can only book / cancel their OWN place (IMP-01).
    CONSTRAINT ck_booking_member_books_only_self
        CHECK (booked_by_member_id IS NULL OR booked_by_member_id = member_id),
    CONSTRAINT ck_booking_member_cancels_only_self
        CHECK (cancelled_by_member_id IS NULL OR cancelled_by_member_id = member_id),

    -- Status and cancellation columns agree (MODEL sec. 12.3): booked = no
    -- cancellation data; cancelled = when + exactly one canceller.
    CONSTRAINT ck_booking_cancellation_consistent CHECK (
           (status = 'booked'
            AND cancelled_at IS NULL AND cancelled_by_staff_id IS NULL AND cancelled_by_member_id IS NULL)
        OR (status = 'cancelled'
            AND cancelled_at IS NOT NULL
            AND num_nonnulls(cancelled_by_staff_id, cancelled_by_member_id) = 1)
    ),
    CONSTRAINT ck_booking_cancelled_after_booked CHECK (cancelled_at >= booked_at),

    -- RESTRICT throughout: bookings are dispute evidence; nothing they point
    -- to may disappear (members are anonymised, sessions cancelled).
    CONSTRAINT fk_booking_member FOREIGN KEY (member_id)
        REFERENCES akoma.member (member_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_booking_session FOREIGN KEY (session_id)
        REFERENCES akoma.class_session (session_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_booking_booked_by_staff FOREIGN KEY (booked_by_staff_id)
        REFERENCES akoma.staff (staff_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_booking_booked_by_member FOREIGN KEY (booked_by_member_id)
        REFERENCES akoma.member (member_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_booking_cancelled_by_staff FOREIGN KEY (cancelled_by_staff_id)
        REFERENCES akoma.staff (staff_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_booking_cancelled_by_member FOREIGN KEY (cancelled_by_member_id)
        REFERENCES akoma.member (member_id) ON DELETE RESTRICT ON UPDATE RESTRICT
);

-- BKG-03: at most ONE ACTIVE booking per member per session (stops the
-- booking-95 duplicate), while a member may still cancel and book again -
-- the cancelled row stays as history. Partial unique index: only rows with
-- status = 'booked' take part in the uniqueness check.
CREATE UNIQUE INDEX uq_booking_one_active_per_member_session
    ON akoma.booking (member_id, session_id)
    WHERE status = 'booked';

COMMENT ON TABLE  akoma.booking IS 'Bookings (event records). Never deleted; status moves booked -> cancelled only.';
COMMENT ON COLUMN akoma.booking.booked_at IS 'When the booking was made. Migrated rows: session start time (AMB-06).';
COMMENT ON COLUMN akoma.booking.legacy_booking_id IS 'booking_id from class_bookings.csv, for tracing old references and Phase 3/4 evidence.';

COMMIT;
