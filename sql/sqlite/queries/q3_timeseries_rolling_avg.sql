-- q3_timeseries_rolling_avg.sql
-- Rolling average over each run’s time series using a window function.
-- Edit the VALUES row to select a run and the window size (in rows).

WITH params (
  run_id,        -- set to a specific run id, or NULL to auto-pick recent runs
  window_rows,   -- trailing window length in rows (e.g., 5)
  sim_filter,    -- e.g., 'advection' or NULL for all
  created_from,  -- ISO8601 lower bound inclusive or NULL
  created_to,    -- ISO8601 upper bound exclusive or NULL
  limit_runs     -- when run_id is NULL, how many most-recent runs to include
) AS (
  VALUES (NULL, 5, NULL, NULL, NULL, 1)
),

-- Choose which run(s) to plot/analyze.
selected_runs AS (
  SELECT id AS run_id
  FROM runs, params p
  WHERE
    (p.run_id IS NULL OR id = p.run_id)
    AND (p.sim_filter  IS NULL OR sim = p.sim_filter)
    AND (p.created_from IS NULL OR created_at >= p.created_from)
    AND (p.created_to   IS NULL OR created_at <  p.created_to)
  ORDER BY created_at DESC
  LIMIT (SELECT CASE WHEN run_id IS NULL THEN limit_runs ELSE 1000000 END FROM params)
)

SELECT
  ts.run_id,
  ts.t,
  ts.value AS raw_value,
  -- Trailing moving average: the last `window_rows` samples ending at current row.
  AVG(ts.value) OVER (
    PARTITION BY ts.run_id
    ORDER BY ts.t
    ROWS BETWEEN (SELECT window_rows FROM params) PRECEDING AND CURRENT ROW
  ) AS rolling_avg
FROM timeseries ts
JOIN selected_runs sr
  ON sr.run_id = ts.run_id
ORDER BY ts.run_id, ts.t;

-- Notes
-- - Window is row-based (not time-based): ROWS BETWEEN N PRECEDING AND CURRENT ROW.
-- - Uses PRIMARY KEY (run_id, t) ordering from `timeseries` for efficient scans.
-- - Adjust `window_rows` in the params CTE to change smoothing strength.
-- - To target a specific run, set params.run_id to that id.
