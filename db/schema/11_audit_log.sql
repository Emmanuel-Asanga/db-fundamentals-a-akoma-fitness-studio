-- =====================================================================
-- 11_audit_log.sql
-- Who changed which row, when, from what to what (FR-15, FR-16, AUD-01..08).
-- Technical accountability record, separate from business history (MODEL sec. 8.1).
-- Rows are written ONLY by database triggers (Activity 5), which also block
-- UPDATE and DELETE on this table. Business questions never read it (AUD-06).
-- =====================================================================
BEGIN;

CREATE TABLE akoma.audit_log (
    audit_id              bigint      GENERATED ALWAYS AS IDENTITY,
    entity_name           text        NOT NULL,   -- which table
    record_id             bigint      NOT NULL,   -- which row (NO foreign key, see below)
    action                text        NOT NULL,
    changed_at            timestamptz NOT NULL DEFAULT now(),
    changed_by_staff_id   bigint,
    changed_by_member_id  bigint,
    old_values            jsonb,                  -- row before the change
    new_values            jsonb,                  -- row after the change
    -- The database login of the session that made the change (evaluation issue 10,
    -- 2026-12-12). Filled by the default, never by the application. It is recorded
    -- NEXT TO the named actor: with one shared application login it shows "the
    -- application" vs. "an admin in psql", not the person (DESIGN_RATIONALE 9.5).
    -- NULL on rows written before db/dev_changes/012 added it.
    session_login         text        DEFAULT session_user,

    CONSTRAINT pk_audit_log PRIMARY KEY (audit_id),

    CONSTRAINT ck_audit_log_entity_name CHECK (entity_name IN (
        'staff', 'trainer', 'member', 'membership_plan', 'plan_price',
        'membership_period', 'class_type', 'class_session', 'booking', 'member_note',
        'attendance', 'session_register',     -- attendance improvement (20_attendance.sql)
        'room')),                             -- rooms (08a_room.sql, AMB-01)
    CONSTRAINT ck_audit_log_action CHECK (action IN ('insert', 'update', 'delete')),

    -- AUD-08: a change with no identifiable actor is refused.
    CONSTRAINT ck_audit_log_exactly_one_actor
        CHECK (num_nonnulls(changed_by_staff_id, changed_by_member_id) = 1),

    -- Old/new values must fit the action, and member notes are NEVER copied
    -- (health data must not spread to a less protected table - MODEL sec. 11 point 4):
    --   member_note : no values at all (note id + action + actor only)
    --   insert      : new only      update : old and new      delete : old only
    CONSTRAINT ck_audit_log_values_match_action CHECK (
           (entity_name = 'member_note' AND old_values IS NULL AND new_values IS NULL)
        OR (entity_name <> 'member_note' AND (
               (action = 'insert' AND old_values IS NULL     AND new_values IS NOT NULL)
            OR (action = 'update' AND old_values IS NOT NULL AND new_values IS NOT NULL)
            OR (action = 'delete' AND old_values IS NOT NULL AND new_values IS NULL)))
    ),

    -- record_id has NO foreign key on purpose (MODEL sec. 6.1): one log covers twelve
    -- tables, and an entry must outlive the row it describes (e.g. a note removed
    -- by retention). The ACTOR columns do have FKs: "who" must always resolve.
    CONSTRAINT fk_audit_log_changed_by_staff FOREIGN KEY (changed_by_staff_id)
        REFERENCES akoma.staff (staff_id) ON DELETE RESTRICT ON UPDATE RESTRICT,
    CONSTRAINT fk_audit_log_changed_by_member FOREIGN KEY (changed_by_member_id)
        REFERENCES akoma.member (member_id) ON DELETE RESTRICT ON UPDATE RESTRICT
);

COMMENT ON TABLE  akoma.audit_log IS 'Append-only change log written by triggers. Never holds member note content.';
COMMENT ON COLUMN akoma.audit_log.record_id IS 'Primary key value of the changed row in entity_name. No FK by design.';
COMMENT ON COLUMN akoma.audit_log.session_login IS 'Database login (session_user) that made the change; NULL for rows written before 012.';

COMMIT;
