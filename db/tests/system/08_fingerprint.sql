-- =====================================================================
-- Phase 9 · Activity 8 · schema fingerprint (READ ONLY)
-- db/tests/system/08_fingerprint.sql
--
-- Prints one line per schema object, so that the REAL database "akoma"
-- can be compared with a fresh build from the scripts ("akoma_verify").
-- Covers: columns (type, nullability, default), constraint definitions,
-- (Activity 8 retest fix, DEF-T05: function bodies are hashed with CRLF line
-- endings normalised to LF, so a Windows checkout and a git (LF) checkout of the
-- same source give the same hash; any change to the code itself still differs.)
-- indexes, triggers (incl. enabled state), function bodies (md5 + security
-- definer), table grants to the application roles, and the database's
-- time-zone setting. Row DATA is never read.
-- The session is read-only: PostgreSQL refuses any write.
--   psql -X -At -d <db> -f db/tests/system/08_fingerprint.sql
-- =====================================================================
\set QUIET on
SET SESSION CHARACTERISTICS AS TRANSACTION READ ONLY;
\set ON_ERROR_STOP 1
SELECT line FROM (
    SELECT 'column|' || table_schema || '.' || table_name || '.' || column_name || '|' || data_type
           || coalesce('(' || character_maximum_length || ')', '') || coalesce(' ' || numeric_precision || ',' || numeric_scale, '')
           || '|nullable=' || is_nullable || '|default=' || coalesce(column_default, '') || '|identity=' || is_identity AS line
      FROM information_schema.columns WHERE table_schema IN ('akoma', 'akoma_private')
    UNION ALL
    SELECT 'constraint|' || n.nspname || '.' || c.relname || '.' || k.conname || '|' || pg_get_constraintdef(k.oid) || '|validated=' || k.convalidated
      FROM pg_constraint k JOIN pg_class c ON c.oid = k.conrelid JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname IN ('akoma', 'akoma_private')
    UNION ALL
    SELECT 'index|' || schemaname || '.' || indexname || '|' || indexdef
      FROM pg_indexes WHERE schemaname IN ('akoma', 'akoma_private')
    UNION ALL
    SELECT 'trigger|' || n.nspname || '.' || c.relname || '.' || t.tgname || '|enabled=' || t.tgenabled::text || '|' || pg_get_triggerdef(t.oid)
      FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname IN ('akoma', 'akoma_private') AND NOT t.tgisinternal
    UNION ALL
    SELECT 'function|' || n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')|body_md5=' || md5(replace(p.prosrc, E'\r\n', E'\n'))
           || '|security_definer=' || p.prosecdef || '|config=' || coalesce(array_to_string(p.proconfig, ','), '')
      FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname IN ('akoma', 'akoma_private')
    UNION ALL
    SELECT 'grant|' || table_schema || '.' || table_name || '|' || grantee || '|' || privilege_type
      FROM information_schema.role_table_grants
     WHERE table_schema IN ('akoma', 'akoma_private') AND grantee IN ('akoma_app_role', 'akoma_notes_role', 'akoma_admin', 'PUBLIC')
    UNION ALL
    SELECT 'schema_grant|' || n.nspname || '|' || r.rolname || '|usage=' || has_schema_privilege(r.rolname, n.nspname, 'USAGE')
      FROM pg_namespace n CROSS JOIN pg_roles r
     WHERE n.nspname IN ('akoma', 'akoma_private') AND r.rolname IN ('akoma_app_role', 'akoma_notes_role')
    UNION ALL
    SELECT 'database_setting|' || array_to_string(s.setconfig, ',')
      FROM pg_db_role_setting s WHERE s.setdatabase = (SELECT oid FROM pg_database WHERE datname = current_database()) AND s.setrole = 0
    UNION ALL
    SELECT 'extension|' || extname FROM pg_extension WHERE extname <> 'plpgsql'
) x
ORDER BY line;
