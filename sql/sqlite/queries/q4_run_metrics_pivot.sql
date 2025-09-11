-- q4_runs_metrics_pivot.sql
-- Pivot metrics (rows → columns) so each run is a single row with named metrics.
-- Uses conditional aggregation; extend by adding more CASE expressions.

WITH params (
  sim_filter,    -- e.g., 'advection' or NULL for all
  created_from,  -- ISO8601 lower bound inclusive or NULL
  created_to,    -- ISO8601 upper bound exclusive or NULL
  sort_metric,   -- which metric to sort by: 'rmse' | 'max_T' | 'final'
  limit_rows     -- how many rows to return
) AS (
  VALUES (NULL, NULL, NULL, 'rmse', 25)
),

pivoted AS (
  SELECT
    r.id                                   AS run_id,
    r.sim,
    r.created_at,
    json_extract(r.params_json, '$.d')      AS d,
    json_extract(r.params_json, '$.v')      AS v,
    json_extract(r.params_json, '$.dt')     AS dt,
    json_extract(r.params_json, '$.nsteps') AS nsteps,
    json_extract(r.params_json, '$.x0')     AS x0,
    json_extract(r.params_json, '$.f')      AS f,

    -- Pivot: one column per metric name. Add more CASEs to extend.
    MAX(CASE WHEN m.name = 'rmse'  THEN m.value END) AS rmse,
    MAX(CASE WHEN m.name = 'max_T' THEN m.value END) AS max_T,
    MAX(CASE WHEN m.name = 'final' THEN m.value END) AS final
  FROM runs r
  JOIN params p
  JOIN metrics m ON m.run_id = r.id
  WHERE
    (p.sim_filter  IS NULL OR r.sim = p.sim_filter)           -- uses idx_runs_sim_created when combined with time
    AND (p.created_from IS NULL OR r.created_at >= p.created_from)
    AND (p.created_to   IS NULL OR r.created_at <  p.created_to)
  GROUP BY r.id
)

SELECT
  *,
  -- Sort key chosen by param; NULLs naturally fall last with DESC in SQLite.
  CASE (SELECT sort_metric FROM params)
    WHEN 'rmse'  THEN rmse
    WHEN 'max_T' THEN max_T
    WHEN 'final' THEN final
  END AS sort_value
FROM pivoted
ORDER BY sort_value DESC, created_at DESC
LIMIT (SELECT limit_rows FROM params);

-- Notes
-- - Missing metrics appear as NULL. With DESC ordering, NULLs sort last in SQLite.
-- - Add new metrics by repeating the MAX(CASE WHEN m.name = '...' THEN m.value END) pattern.
-- - Filtering by sim/time benefits from runs(sim, created_at); joins use PK/FK on (runs.id = metrics.run_id).
