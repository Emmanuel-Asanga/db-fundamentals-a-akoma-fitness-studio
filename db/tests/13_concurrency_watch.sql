-- =====================================================================
-- 13_concurrency_watch.sql  -  OPTIONAL, window C, while window B hangs.
-- Shows that B is waiting on a lock held by A (read-only).
-- =====================================================================
SELECT pid,
       state,
       wait_event_type,
       wait_event,
       pg_blocking_pids(pid) AS blocked_by,
       left(regexp_replace(query, '\s+', ' ', 'g'), 70) AS query
FROM   pg_stat_activity
WHERE  datname = 'akoma' AND pid <> pg_backend_pid()
ORDER  BY pid;
