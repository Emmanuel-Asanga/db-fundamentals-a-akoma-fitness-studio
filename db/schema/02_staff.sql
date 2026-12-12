-- =====================================================================
-- 02_staff.sql
-- Everyone who works for the studio, plus one "system" row used as the
-- actor for the legacy CSV import (AMB-23, AMB-29).
-- Referenced by: trainer, plan_price, membership_period, class_session,
-- booking, audit_log, member_note (all "who did this" columns).
-- =====================================================================
BEGIN;

CREATE TABLE akoma.staff (
    staff_id    bigint      GENERATED ALWAYS AS IDENTITY,
    full_name   text        NOT NULL,
    role        text        NOT NULL,
    is_active   boolean     NOT NULL DEFAULT true,
    created_at  timestamptz NOT NULL DEFAULT now(),
    -- The staff member's OWN database login, if they have one (evaluation,
    -- 2026-12-12, D-03). A session connected with it may act only as this
    -- staff member (akoma.set_actor_staff). Set by an administrator; the
    -- shared application login is nobody's own login. Last column, so a
    -- database migrated by db/dev_changes/014 has the same column order.
    db_login    text,

    CONSTRAINT pk_staff PRIMARY KEY (staff_id),
    CONSTRAINT uq_staff_db_login UNIQUE (db_login),
    CONSTRAINT ck_staff_db_login_format CHECK (db_login ~ '^[a-z_][a-z0-9_]{0,62}$'),
    CONSTRAINT ck_staff_full_name_not_blank CHECK (btrim(full_name) <> ''),
    CONSTRAINT ck_staff_full_name_length    CHECK (char_length(full_name) <= 200),   -- E-06 decision (as member)
    -- "trainer" is deliberately NOT a role: being a trainer means having a
    -- row in akoma.trainer (MODEL.md sec. 12.3 fix 1). "general" = staff with no
    -- office/system access, e.g. a trainer who only teaches (DEV-02).
    CONSTRAINT ck_staff_role CHECK (role IN ('owner', 'manager', 'front_desk', 'general', 'system'))
);

-- At most one "system" staff row, so "Legacy import" is one unambiguous
-- identity. Partial unique index: uniqueness applies only to rows where
-- role = 'system'; any number of owners, managers and front desk staff.
CREATE UNIQUE INDEX uq_staff_single_system_row
    ON akoma.staff (role)
    WHERE role = 'system';

COMMENT ON TABLE  akoma.staff IS 'People who work for the studio, plus one system identity for legacy imports.';
COMMENT ON COLUMN akoma.staff.role IS 'Access role: owner | manager | front_desk | general (no office access) | system. Teaching is recorded in akoma.trainer, not here.';
COMMENT ON COLUMN akoma.staff.is_active IS 'False when the person has left. Staff are deactivated, never deleted.';
COMMENT ON COLUMN akoma.staff.db_login IS 'The staff member''s own database login (optional). A session with this login may act only as this staff member.';

COMMIT;
