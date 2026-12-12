-- =====================================================================
-- 04_member.sql
-- A customer of the studio. Exists with or without bookings (BQ3).
-- Referenced by: membership_period, booking, audit_log, member_note.
-- Decisions: Q1 (email stored lower-case + UNIQUE), DEV-01 (email NULL
-- only for anonymised members), AMB-26 (anonymise, never delete).
-- =====================================================================
BEGIN;

CREATE TABLE akoma.member (
    member_id   bigint      GENERATED ALWAYS AS IDENTITY,
    full_name   text        NOT NULL,
    email       text,                       -- mandatory unless anonymised (see CHECK)
    phone       text,                       -- optional (AMB-27)
    status      text        NOT NULL DEFAULT 'active',
    created_at  timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT pk_member PRIMARY KEY (member_id),

    -- One member per email address. Because the CHECK below forces
    -- lower-case, "Kwame.O@..." and "kwame.o@..." cannot both exist (DQ-01).
    -- UNIQUE treats NULLs as distinct, so many anonymised members may have no email.
    CONSTRAINT uq_member_email UNIQUE (email),

    CONSTRAINT ck_member_full_name_not_blank CHECK (btrim(full_name) <> ''),
    -- Owner decision 2026-12-12 (Phase 9, E-06): a name is at most 200 characters,
    -- so a runaway paste or a script cannot store a 10,000-character "name".
    CONSTRAINT ck_member_full_name_length    CHECK (char_length(full_name) <= 200),
    CONSTRAINT ck_member_email_normalised   CHECK (email = lower(btrim(email))),
    -- Basic shape only (something@something.something); not full RFC validation.
    CONSTRAINT ck_member_email_format       CHECK (email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
    -- Stored as digits (optional leading +). Text, not a number: "0244..." keeps its 0.
    CONSTRAINT ck_member_phone_format       CHECK (phone ~ '^\+?[0-9]{7,15}$'),
    CONSTRAINT ck_member_status             CHECK (status IN ('active', 'anonymised')),
    -- DEV-01: an active member must have an email.
    CONSTRAINT ck_member_email_required_unless_anonymised
        CHECK (status = 'anonymised' OR email IS NOT NULL),
    -- AMB-26: an anonymised member keeps no contact details.
    CONSTRAINT ck_member_anonymised_has_no_contact
        CHECK (status <> 'anonymised' OR (email IS NULL AND phone IS NULL))
);

COMMENT ON TABLE  akoma.member IS 'Studio customers. Anonymised, never deleted, once they have history (AMB-26); only a member created by mistake may be deleted (AMB-47).';
COMMENT ON COLUMN akoma.member.email  IS 'Lower-case; unique; NULL only when status = anonymised.';
COMMENT ON COLUMN akoma.member.status IS 'active | anonymised. "Left" is derived from having no open membership period.';

COMMIT;
