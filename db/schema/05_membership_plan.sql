-- =====================================================================
-- 05_membership_plan.sql
-- A product the studio sells: MONTHLY, CLASS_PACK, PAY_AS_YOU_GO.
-- Prices live in plan_price (history), not here.
-- Referenced by: plan_price, membership_period.
-- =====================================================================
BEGIN;

CREATE TABLE akoma.membership_plan (
    plan_id       bigint  GENERATED ALWAYS AS IDENTITY,
    plan_code     text    NOT NULL,
    plan_name     text    NOT NULL,
    billing_unit  text    NOT NULL,   -- "per month", "per 10 classes", "per class" (MODEL sec. 12.4)
    is_active     boolean NOT NULL DEFAULT true,

    CONSTRAINT pk_membership_plan PRIMARY KEY (plan_id),
    CONSTRAINT uq_membership_plan_code UNIQUE (plan_code),
    -- Codes as used in the CSV files: upper case, digits, underscores.
    CONSTRAINT ck_membership_plan_code_format CHECK (plan_code ~ '^[A-Z][A-Z0-9_]*$'),
    CONSTRAINT ck_membership_plan_name_not_blank CHECK (btrim(plan_name) <> ''),
    CONSTRAINT ck_membership_plan_billing_unit_not_blank CHECK (btrim(billing_unit) <> '')
);

COMMENT ON TABLE  akoma.membership_plan IS 'Membership products. Withdrawn with is_active = false, never deleted.';
COMMENT ON COLUMN akoma.membership_plan.billing_unit IS 'Defines the product; a changed unit is a new plan (AMB-32).';

COMMIT;
