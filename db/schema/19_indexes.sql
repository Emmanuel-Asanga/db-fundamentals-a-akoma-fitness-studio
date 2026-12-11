-- =====================================================================
-- 19_indexes.sql   (Activity 6 - indexes justified by real queries)
--
-- PostgreSQL ALREADY creates an index for every PRIMARY KEY, UNIQUE and
-- EXCLUDE constraint. It does NOT create one for foreign-key columns.
-- Each index below speeds up reads but costs a little on every INSERT/UPDATE
-- of its table (the index must be updated too) plus disk space. So an index
-- is added only where a frequent query or a business question needs it.
--
-- Plain CREATE INDEX briefly blocks writes to the table while it builds.
-- On these small/empty tables that is instant. On a large live table use
-- CREATE INDEX CONCURRENTLY (cannot run inside BEGIN ... COMMIT).
-- =====================================================================
BEGIN;

-- 1. Active bookings of ONE session.
--    Used by: the capacity trigger on EVERY booking (count WHERE session_id = ?
--    AND status = 'booked'), BQ1 booked-vs-capacity, joins session -> booking.
--    Without it each booking scans the whole booking table, while holding the
--    session lock - the slower the count, the longer other bookers wait.
CREATE INDEX ix_booking_session_status ON akoma.booking (session_id, status);

-- 2. One member's bookings in time order.
--    Used by: BQ4 (Kwame's booking history for a dispute), BQ3 (members with no
--    recent booking), member screens in the Java app. The existing unique index
--    (member_id, session_id) is PARTIAL (active bookings only), so it cannot
--    find cancelled bookings - which a dispute needs.
CREATE INDEX ix_booking_member_booked_at ON akoma.booking (member_id, booked_at);

-- 3. Sessions in a date range.
--    Used by: BQ1 and BQ2 (February sessions), BQ3 (last 30 days), the
--    timetable. The trainer EXCLUDE index is partial (scheduled only) and
--    starts with trainer_id, so it does not serve "all sessions in a month".
CREATE INDEX ix_class_session_starts_at ON akoma.class_session (starts_at);

-- 4. Audit history of one record.
--    Used by: dispute investigation - "show every change to booking 26".
--    The audit log grows with every change in the database, so without this
--    index each investigation reads the entire log.
CREATE INDEX ix_audit_log_entity_record ON akoma.audit_log (entity_name, record_id, changed_at);

COMMIT;
