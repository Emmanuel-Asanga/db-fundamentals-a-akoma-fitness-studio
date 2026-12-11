-- =====================================================================
-- 03_trainer.sql
-- A staff member who can lead class sessions (specialisation of staff).
-- Relationship: staff 1 - 0..1 trainer. Referenced by: class_session.
-- =====================================================================
BEGIN;

CREATE TABLE akoma.trainer (
    -- Not an identity column: the value IS the staff member's id.
    trainer_id  bigint  NOT NULL,
    is_active   boolean NOT NULL DEFAULT true,

    -- PK on trainer_id  => a staff member can be a trainer at most once (the "0..1").
    CONSTRAINT pk_trainer PRIMARY KEY (trainer_id),

    -- FK to staff       => every trainer is an existing staff member (the "1").
    -- ON DELETE RESTRICT: a staff member who is a trainer cannot be deleted;
    --   their sessions are history (BQ2). Deactivate instead (is_active = false).
    -- ON UPDATE RESTRICT: staff ids never change (identity keys).
    CONSTRAINT fk_trainer_staff FOREIGN KEY (trainer_id)
        REFERENCES akoma.staff (staff_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
);

COMMENT ON TABLE  akoma.trainer IS 'Staff members who can lead class sessions. trainer_id = staff.staff_id.';
COMMENT ON COLUMN akoma.trainer.is_active IS 'False when the person no longer teaches. Trainers are deactivated, never deleted.';

COMMIT;
