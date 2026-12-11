-- =====================================================================
-- 07_membership_period.sql
-- "Member M was on plan P from start_date until end_date" (FR-03, FR-04).
-- Resolves the many-to-many Member <-> Plan over time, at most one plan
-- on any date (PLN-01).
--
-- Date meaning (half-open period, MODEL sec. 8.2):
--   start_date <= D < end_date ; end_date NULL = still current.
--   A plan change on 2025-02-10 = old period ends 2025-02-10 (exclusive),
--   new period starts 2025-02-10: no gap, no overlap, one answer per day.
-- Plan on date D (BQ5): start_date <= D AND (end_date IS NULL OR D < end_date).
-- Planned for Activity 5: end_date may be set once and never changed
-- (PLN-04); back-dating limited (AMB-35).
-- =====================================================================
BEGIN;

CREATE TABLE akoma.membership_period (
    period_id             bigint      GENERATED ALWAYS AS IDENTITY,
    member_id             bigint      NOT NULL,
    plan_id               bigint      NOT NULL,
    start_date            date        NOT NULL,   -- inclusive
    end_date              date,                   -- exclusive; NULL = current
    recorded_by_staff_id  bigint      NOT NULL,   -- who entered the change (AMB-13)
    recorded_at           timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_membership_period PRIMARY KEY (period_id),

    -- A period lasts at least one day. Also needed because an empty range
    -- ([D, D)) overlaps nothing and would slip past the EXCLUDE below.
    CONSTRAINT ck_membership_period_end_after_start
        CHECK (end_date IS NULL OR end_date > start_date),

    -- PLN-01: a member's periods never overlap.
    -- Read as: refuse a new row if an existing row has the SAME member_id (=)
    -- AND an OVERLAPPING date range (&&). '[)' = start included, end excluded,
    -- so [2025-01-20, 2025-02-10) and [2025-02-10, NULL) touch but do not overlap.
    -- A NULL end means "unbounded", so this also allows at most ONE current
    -- period per member. Needs btree_gist (script 01) for "member_id WITH =".
    CONSTRAINT ex_membership_period_no_overlap
        EXCLUDE USING gist (
            member_id WITH =,
            daterange(start_date, end_date, '[)') WITH &&
        ),

    -- RESTRICT throughout: plan history is never deleted (MODEL sec. 6.2).
    CONSTRAINT fk_membership_period_member FOREIGN KEY (member_id)
        REFERENCES akoma.member (member_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_membership_period_plan FOREIGN KEY (plan_id)
        REFERENCES akoma.membership_plan (plan_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_membership_period_recorded_by FOREIGN KEY (recorded_by_staff_id)
        REFERENCES akoma.staff (staff_id) ON DELETE RESTRICT ON UPDATE RESTRICT
);

COMMENT ON TABLE  akoma.membership_period IS 'Plan history per member. Half-open periods [start_date, end_date); never overlapping.';
COMMENT ON COLUMN akoma.membership_period.end_date IS 'Exclusive. NULL = current plan. Set once when the member changes plan or leaves.';

COMMIT;
