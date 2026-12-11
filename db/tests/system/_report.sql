-- Phase 9: print p9_result, a summary, and fail the psql step if any row is FAIL.
\echo
\echo '==================== results ===================='
SELECT test_id, req, status, left(description, 72) AS description, left(expected, 40) AS expected, left(actual, 90) AS actual
FROM p9_result ORDER BY seq;
\echo
\echo '---- Full detail of every row that is not PASS ----'
\x on
SELECT test_id, req, status, description, expected, actual FROM p9_result WHERE status <> 'PASS' ORDER BY seq;
\x off
SELECT status, count(*) AS tests FROM p9_result GROUP BY status ORDER BY status;
DO $$
DECLARE v_fail int := (SELECT count(*) FROM p9_result WHERE status = 'FAIL');
BEGIN
    IF v_fail > 0 THEN
        RAISE EXCEPTION '% test(s) FAILED (see the table above)', v_fail;
    END IF;
    RAISE NOTICE 'No FAIL rows.';
END $$;
