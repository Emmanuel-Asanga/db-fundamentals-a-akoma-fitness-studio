-- =====================================================================
-- 00_build_all.sql - builds the complete schema in dependency order.
-- Usage (from the repository root, database must already exist):
--   psql -U postgres -d <database> -v ON_ERROR_STOP=1 -f db/schema/00_build_all.sql
-- Each script runs in its own transaction. db/dev_changes/ is NOT needed
-- for a fresh build: every fix is already folded into these scripts.
-- =====================================================================
\set ON_ERROR_STOP 1
\ir 01_extensions_and_schemas.sql
\ir 02_staff.sql
\ir 03_trainer.sql
\ir 04_member.sql
\ir 05_membership_plan.sql
\ir 06_plan_price.sql
\ir 07_membership_period.sql
\ir 08_class_type.sql
\ir 08a_room.sql
\ir 09_class_session.sql
\ir 10_booking.sql
\ir 11_audit_log.sql
\ir 12_member_note.sql
\ir 13_booking_rules.sql
\ir 14_roles.sql
\ir 15_actor_context.sql
\ir 16_history_rules.sql
\ir 17_audit.sql
\ir 18_privileges.sql
\ir 19_indexes.sql
\ir 20_attendance.sql
\echo '>>> schema build complete'
