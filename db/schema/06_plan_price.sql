-- =====================================================================
-- 06_plan_price.sql
-- What a plan costs from a given date (price history, FR-05, PLN-07).
-- A price change is a NEW row; old rows are never updated.
-- Price on date D = the row with the latest effective_from <= D.
-- Relationship: membership_plan 1 - 1..* plan_price. The "at least one"
-- side is ensured by creating a plan and its first price in one
-- transaction (application/seed); an FK can only enforce the "1" side.
-- Planned for Activity 5: no back-dating trigger (PLN-12, AMB-38).
-- =====================================================================
BEGIN;

CREATE TABLE akoma.plan_price (
    plan_price_id         bigint        GENERATED ALWAYS AS IDENTITY,
    plan_id               bigint        NOT NULL,
    amount_ghs            numeric(10,2) NOT NULL,   -- exact money, Ghana cedis
    -- Decision 2026-12-12 (Phase 9, DB-10d): input with more than 2 decimals is
    -- ROUNDED half-up to the pesewa (150.005 -> 150.01), as a till would. It is
    -- not refused: numeric(10,2) rounds before any CHECK or trigger sees the
    -- value, so refusing would need a different column type for a case the
    -- owner never raised. Prices are entered by owners/managers only.
    effective_from        date          NOT NULL,   -- whole day; no end date (next row ends it)
    recorded_by_staff_id  bigint        NOT NULL,   -- who entered it (AUD-01)
    recorded_at           timestamptz   NOT NULL DEFAULT now(),

    CONSTRAINT pk_plan_price PRIMARY KEY (plan_price_id),

    -- One price per plan per start date, so "price on date D" has exactly
    -- one answer. Its index (plan_id, effective_from) also serves the FK on
    -- plan_id and the price-on-date lookup.
    CONSTRAINT uq_plan_price_plan_effective_from UNIQUE (plan_id, effective_from),

    CONSTRAINT ck_plan_price_amount_positive CHECK (amount_ghs > 0),   -- PLN-08, AMB-17

    -- RESTRICT: a plan with prices is history; withdraw it, don't delete it.
    CONSTRAINT fk_plan_price_plan FOREIGN KEY (plan_id)
        REFERENCES akoma.membership_plan (plan_id)
        ON DELETE RESTRICT ON UPDATE RESTRICT,
    -- RESTRICT: "who set this price" must stay answerable.
    CONSTRAINT fk_plan_price_recorded_by FOREIGN KEY (recorded_by_staff_id)
        REFERENCES akoma.staff (staff_id)
        ON DELETE RESTRICT ON UPDATE RESTRICT
);

COMMENT ON TABLE  akoma.plan_price IS 'Dated plan prices. Never updated; a new price is a new row.';
COMMENT ON COLUMN akoma.plan_price.effective_from IS 'Price applies from the start of this date until the next row for the same plan.';

COMMIT;
