-- q5_slow_vs_indexed.sql
-- Purpose: a query that is intentionally slower without indexes, then faster after:
--   - idx_metrics_name_value  ON metrics(name, value DESC)
--   - idx_runs_sim_created    ON runs(sim, created_at)
--
-- How to use:
--   1) Run EXPLAIN QUERY PLAN on this file BEFORE applying 01_indexes.sql
--   2) Apply sql/sqlite/01_indexes.sql
--   3) Run EXPLAIN QUERY PLAN again and compare plans
--
-- Expected planner changes:
--   - Before: full scan on metrics + explicit sort for ORDER BY value DESC
--   - After : index range on metrics(name=?) with descending value order, plus
--             selective filtering on runs(sim, created_at) using its index

WITH params (
  metric_name,   -- e.g., 'rmse' | 'max_T' | 'final'
  k,             -- top-k limit
  sim_filter,    -- e.g., 'advection' | 'reaction' | 'benchmark' | NULL for all
  created_from,  -- ISO8601 UTC lower bound inclusive, e.g. '2025-09-08T00:00:00Z' or NULL
  created_to     -- ISO8601 UTC upper bound exclusive, e.g. '2025-09-12T00:00:00Z' or NULL
) AS (
  VALUES ('rmse', 20, 'advection', NULL, NULL)
)

SELECT
  r.id            AS run_id,
  r.sim,
  r.created_at,
  m.value         AS metric_value,
  json_extract(r.params_json, '$.d')  AS d,
  json_extract(r.params_json, '$.v')  AS v
FROM params p
JOIN metrics m
  ON m.name = p.metric_name              -- before: scan+sort; after: uses (name, value DESC)
JOIN runs r
  ON r.id = m.run_id
WHERE
  (p.sim_filter  IS NULL OR r.sim = p.sim_filter)   -- after: helps with runs(sim, created_at)
  AND (p.created_from IS NULL OR r.created_at >= p.created_from)
  AND (p.created_to   IS NULL OR r.created_at <  p.created_to)
ORDER BY
  m.value DESC                                        -- before: explicit sort; after: index order
LIMIT (SELECT k FROM params);

-- Notes
-- - This query shape is classic “top-k by metric with config filters”.
-- - The runs(sim, created_at) index helps when sim/time filters are set.
-- - The metrics(name, value DESC) index makes ORDER BY … DESC LIMIT k efficient.
