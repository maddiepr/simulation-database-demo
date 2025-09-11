-- q2_agg_by_param_bucket.sql
-- Bucket runs by a JSON parameter (e.g., $.d or $.v) and compute aggregates.
-- Edit the VALUES row to choose param, bucket width, metric, and filters.

WITH params (
  param_name,     -- 'd' or 'v' (JSON key from runs.params_json)
  bucket_width,   -- bucket size (e.g., 0.05 when param_name='d')
  bucket_offset,  -- shift for negatives; keep 0.0 for 'd', adjust for 'v' if desired
  metric_name,    -- metric to aggregate (e.g., 'rmse', 'max_T', 'final')
  sim_filter,     -- e.g., 'advection' or NULL for all
  created_from,   -- ISO8601 lower bound inclusive, e.g., '2025-09-08T00:00:00Z' or NULL
  created_to      -- ISO8601 upper bound exclusive, e.g., '2025-09-12T00:00:00Z' or NULL
) AS (
  VALUES ('d', 0.05, 0.0, 'rmse', NULL, NULL, NULL)
),

-- Extract the chosen JSON parameter as a numeric column per run.
extracted AS (
  SELECT
    r.id              AS run_id,
    r.sim,
    r.created_at,
    CASE p.param_name
      WHEN 'd' THEN CAST(json_extract(r.params_json, '$.d') AS REAL)
      WHEN 'v' THEN CAST(json_extract(r.params_json, '$.v') AS REAL)
      ELSE NULL
    END               AS param_val
  FROM params p
  CROSS JOIN runs r
  WHERE
    (p.sim_filter  IS NULL OR r.sim = p.sim_filter)
    AND (p.created_from IS NULL OR r.created_at >= p.created_from)
    AND (p.created_to   IS NULL OR r.created_at <  p.created_to)
    AND param_val IS NOT NULL
),

-- Attach the chosen metric.
with_metric AS (
  SELECT
    e.run_id,
    e.param_val,
    m.value AS metric_value
  FROM extracted e
  JOIN params p
  JOIN metrics m
    ON m.run_id = e.run_id
   AND m.name   = p.metric_name
)

SELECT
  -- Compute bucket index using width/offset; works well for non-negative params like 'd'.
  -- For potentially negative params like 'v', set bucket_offset in the params CTE.
  CAST( (wm.param_val - p.bucket_offset) / p.bucket_width AS INT )                 AS bucket_idx,
  -- Bucket bounds (inclusive lower, exclusive upper)
  (CAST( (wm.param_val - p.bucket_offset) / p.bucket_width AS INT ) * p.bucket_width + p.bucket_offset)          AS bucket_lo,
  (CAST( (wm.param_val - p.bucket_offset) / p.bucket_width AS INT ) * p.bucket_width + p.bucket_offset + p.bucket_width) AS bucket_hi,
  COUNT(*)                                  AS runs_in_bucket,
  AVG(wm.metric_value)                      AS avg_metric,
  MIN(wm.metric_value)                      AS min_metric,
  MAX(wm.metric_value)                      AS max_metric
FROM with_metric wm
JOIN params p
GROUP BY bucket_idx
ORDER BY bucket_lo;

-- Notes
-- - Uses json_extract on runs.params_json to read the chosen parameter.
-- - For negative-valued params (e.g., 'v'), consider setting bucket_offset to center buckets (e.g., 1.0 or 2.0).
-- - runs(sim, created_at) index helps when sim/time filters are applied.
