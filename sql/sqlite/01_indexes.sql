-- sql/sqlite/01_indexes.sql
-- Indexes applied after capturing the “before” EXPLAIN plan.
-- Goal: speed up top-k metric lookups and filters by sim/time.

PRAGMA foreign_keys = ON;

BEGIN;

-- metrics(name, value DESC):
--   Supports queries like:
--     WHERE name = 'rmse'           -- selective on 'name'
--     ORDER BY value DESC LIMIT k    -- top-k without a full sort
CREATE INDEX IF NOT EXISTS idx_metrics_name_value
ON metrics(name, value DESC);

-- runs(sim, created_at):
--   Supports filters and ranges such as:
--     WHERE sim = 'advection' AND created_at BETWEEN ... AND ...
--   Also helps join paths that first narrow runs by sim/time.
CREATE INDEX IF NOT EXISTS idx_runs_sim_created
ON runs(sim, created_at);

-- Note on timeseries:
--   Primary key is (run_id, t) and the table is WITHOUT ROWID,
--   so ordered per-run scans for window functions are already covered.
--   No extra index needed here.

COMMIT;

-- Update SQLite’s statistics so the planner sees fresh cardinalities.
ANALYZE;
