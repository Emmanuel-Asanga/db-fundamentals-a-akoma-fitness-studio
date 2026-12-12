-- =====================================================================
-- 01_legacy_staging.sql - raw CSV copies, unchanged, as evidence.
-- Every column is TEXT: the files are loaded exactly as written, with no
-- conversion that could fail or silently alter a value. Conversion happens
-- later, in SQL, where every step is visible and checked.
-- The CSV files themselves are only READ (\copy ... FROM), never written.
-- legacy is admin only. Its member names, e-mails, phone numbers and health
-- notes are needed for the load and the checks, then blanked by
-- 99b_redact_legacy_personal_data.sql (D-04; names and e-mails: issue 9).
-- =====================================================================
CREATE SCHEMA legacy;
COMMENT ON SCHEMA legacy IS 'Raw copies of the original CSV exports (evidence) and the booking import outcome log. Admin only.';
REVOKE ALL ON SCHEMA legacy FROM PUBLIC;

CREATE TABLE legacy.class_bookings (
    booking_id text, member_name text, member_email text, member_phone text, current_plan text,
    class_name text, trainer text, class_capacity text, class_datetime text, member_notes text
);
CREATE TABLE legacy.plans        (plan text, price_ghs text, billing text);
CREATE TABLE legacy.plan_changes (member_email text, old_plan text, new_plan text, changed_on text, changed_by text);

\copy legacy.class_bookings FROM 'data/class_bookings.csv' WITH (FORMAT csv, HEADER true)
\copy legacy.plans          FROM 'data/plans.csv'          WITH (FORMAT csv, HEADER true)
\copy legacy.plan_changes   FROM 'data/plan_changes.csv'   WITH (FORMAT csv, HEADER true)

-- One row per CSV booking: what happened when it was offered to the database.
CREATE TABLE legacy.booking_import_result (
    legacy_booking_id integer     PRIMARY KEY,
    outcome           text        NOT NULL CHECK (outcome IN ('inserted', 'refused')),
    booking_id        bigint,                       -- new id when inserted
    sqlstate          text,                         -- error code when refused
    message           text,                         -- error message when refused
    attempted_at      timestamptz NOT NULL DEFAULT now(),
    CHECK ((outcome = 'inserted') = (booking_id IS NOT NULL))
);
COMMENT ON TABLE legacy.booking_import_result IS 'Outcome of offering each CSV booking to the database. Refused rows are investigation evidence.';
