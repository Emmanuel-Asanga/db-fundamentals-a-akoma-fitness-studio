-- =====================================================================
-- activity3_catalogue.sql - READ-ONLY summary of the built schema.
-- Evidence that every expected table exists with a primary key, and that
-- every foreign key uses a deliberate delete action.
-- =====================================================================

-- 1. Tables, with primary key and constraint counts
SELECT n.nspname || '.' || c.relname                                   AS table_name,
       count(*) FILTER (WHERE k.contype = 'p')                         AS pk,
       count(*) FILTER (WHERE k.contype = 'f')                         AS fks,
       count(*) FILTER (WHERE k.contype = 'u')                         AS uniques,
       count(*) FILTER (WHERE k.contype = 'c')                         AS checks,
       count(*) FILTER (WHERE k.contype = 'x')                         AS excludes
FROM   pg_class c
JOIN   pg_namespace n ON n.oid = c.relnamespace
LEFT   JOIN pg_constraint k ON k.conrelid = c.oid
WHERE  n.nspname IN ('akoma', 'akoma_private') AND c.relkind = 'r'
GROUP  BY 1
ORDER  BY 1;

-- 2. Every foreign key and its delete/update action
SELECT conrelid::regclass  AS from_table,
       conname             AS foreign_key,
       confrelid::regclass AS to_table,
       CASE confdeltype WHEN 'r' THEN 'RESTRICT' WHEN 'a' THEN 'NO ACTION'
                        WHEN 'c' THEN 'CASCADE'  WHEN 'n' THEN 'SET NULL' WHEN 'd' THEN 'SET DEFAULT' END AS on_delete,
       CASE confupdtype WHEN 'r' THEN 'RESTRICT' WHEN 'a' THEN 'NO ACTION'
                        WHEN 'c' THEN 'CASCADE'  WHEN 'n' THEN 'SET NULL' WHEN 'd' THEN 'SET DEFAULT' END AS on_update
FROM   pg_constraint
WHERE  contype = 'f'
  AND  connamespace IN ('akoma'::regnamespace, 'akoma_private'::regnamespace)
ORDER  BY 1, 2;

-- 3. Any CASCADE or SET NULL anywhere? (expected: 0 rows)
SELECT conrelid::regclass AS table_name, conname
FROM   pg_constraint
WHERE  contype = 'f' AND (confdeltype IN ('c','n','d') OR confupdtype IN ('c','n','d'))
  AND  connamespace IN ('akoma'::regnamespace, 'akoma_private'::regnamespace);
