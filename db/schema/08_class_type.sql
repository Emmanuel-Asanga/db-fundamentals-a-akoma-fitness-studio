-- =====================================================================
-- 08_class_type.sql
-- Kinds of class: Yoga, Spin, Strength, HIIT, Pilates, ...
-- Holds DEFAULTS only; each session stores its own capacity (AMB-19).
-- Referenced by: class_session.
-- =====================================================================
BEGIN;

CREATE TABLE akoma.class_type (
    class_type_id             bigint  GENERATED ALWAYS AS IDENTITY,
    name                      text    NOT NULL,
    description               text,
    default_capacity          integer,   -- copied into a new session by the application
    default_duration_minutes  integer,   -- used to propose ends_at for a new session

    CONSTRAINT pk_class_type PRIMARY KEY (class_type_id),
    CONSTRAINT ck_class_type_name_not_blank        CHECK (btrim(name) <> ''),
    CONSTRAINT ck_class_type_description_not_blank CHECK (btrim(description) <> ''),
    CONSTRAINT ck_class_type_default_capacity      CHECK (default_capacity >= 1),
    CONSTRAINT ck_class_type_default_duration      CHECK (default_duration_minutes BETWEEN 1 AND 600)
);

-- Name unique IGNORING case and outer spaces: "Yoga" and "yoga " are the same
-- class type. Unlike email, the name is NOT forced to lower case because it is
-- displayed as typed ("Yoga"), so uniqueness uses an expression index instead.
CREATE UNIQUE INDEX uq_class_type_name_ci ON akoma.class_type (lower(btrim(name)));

COMMENT ON TABLE akoma.class_type IS 'Kinds of class. Defaults only; sessions hold their own capacity and times.';

COMMIT;
