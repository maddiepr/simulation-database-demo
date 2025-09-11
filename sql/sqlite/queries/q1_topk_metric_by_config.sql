-- q1_topk_metric_by_config.sql
-- Top-k runs for a given metric, under optional config filters.
-- Edit the VALUES row to change parameters (metric, k, sim, ranges, time window).

WITH params (
  metric_name,   -- e.g. 'rmse', 'max_T', 'final'
  k,             -- top-k to return
  sim_filter,    -- e.g. 'advection' or NULL for all
  d_min, d_max,  -- numeric range on JSON param $.d (NULL to ignore)
  created_from,  -- ISO8601 (UTC) lower bound inclusive, e.g. '2025-09-08T00:00:00Z'
  created_to     -- ISO8601 (UTC) upper bound exclusive, e.g. '2025-09-12T00:00:00Z'
) AS (
  VALUES ('rmse', 10, 'advection', NULL, NULL, NULL, NULL)
)

SELECT
  r.id                                   AS run_id,
  r.sim,
  r.created_at,
  json_extract(r.params_json, '$.d')     AS d,
  json_extract(r.params_json, '$.v')     AS v,
  json_extract(r.params_json, '$.dt')    AS dt,
  json_extract(r.params_json, '$.nsteps')AS nsteps,
  json_extract(r.params_json, '$.x0')    AS x0,
  json_extract(r.params_json, '$.f')     AS f,
  m.value                                AS metric_value
FROM params p
JOIN metrics m
  ON m.name = p.metric_name              -- uses idx_metrics_name_value
JOIN runs r
  ON r.id = m.run_id
WHERE
  (p.sim_filter IS NULL OR r.sim = p.sim_filter)                                      -- uses idx_runs_sim_created
  AND (p.d_min IS NULL OR json_extract(r.params_json, '$.d') >= p.d_min)
  AND (p.d_max IS NULL OR json_extract(r.params_json, '$.d') <= p.d_max)
  AND (p.created_from IS NULL OR r.created_at >= p.created_from)                      -- ISO8601 text compares correctly
  AND (p.created_to   IS NULL OR r.created_at <  p.created_to)
ORDER BY
  m.value DESC                                                                       -- covered order when (name, value DESC) matches
LIMIT (SELECT k FROM params);

-- Notes
-- - The metrics(name, value DESC) index accelerates the name filter + top-k order.
-- - The runs(sim, created_at) index helps when sim and/or time window filters are set.
-- - JSON params come from runs.params_json via json_extract (SQLite JSON1).
