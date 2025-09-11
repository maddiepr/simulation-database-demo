-- sql/sqlite/00_init.sql
-- -------------------------------------------------------------------------------------
-- Simulation Database Demo - SQLite schema (DDL)
--
-- Why this file:
--    - All downstream pieces (data loader, saved queries, tests, EXPLAIN plans)
--      depend on these tables, primary keys, and foreign keys existing.
--
-- Design Goals (for reviewers/recruiters):
--    - Minimal, analytics-friendly schema representing simulation runs.
--    - JSON-configured runs (validated via SQLite JSON1).
--    - Scalar metrics and dense time series split into normalized tables.
--    - Composite primary keys that match real access paths.
--
-- Notes:
--    - This is the SQLite baseline. A Postgre variant will live under sql/postgres/.
--    - Indices are created later in `01_indexes.sql` so we can show "before vs after"
--      EXPLAIN plans for the "slow vs indexed" query.
-- -------------------------------------------------------------------------------------

-- Enforce foreign keys for this connection (SQLite requires this PRAGMA).
PRAGMA foreign_keys = ON;

-- Optional: wrap DDL in a transaction so the schema creates atomically.
BEGIN;

-- -------------------------------------------------------------------------------------
-- Table: runs
-- One row per simulation run. This JSON config holds flexible parameters
-- (e.g., d, v, steps). We validate it with json_valid() from SQLite's JSON1.
-- -------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS runs (
    id          INTEGER PRIMARY KEY,
    created_at  TEXT    NOT NULL,                       -- rowid PK
    sim         TEXT    NOT NULL,                       -- ISO8601 UTC, e.g. '2025-09-11T14:30:00Z'
    params_json TEXT    NOT NULL,                       -- e.g., 'advection', 'reaction', 'benchmark'
                        CHECK (json_valid(params_json)) -- ensure well-formed JSON
);

-- -------------------------------------------------------------------------------------
-- Table: metrics
-- Named scalar outputs per run (e.g., rmse, max_T, final_value).
-- Composite PK (run_id, name) ensures one value per metric name per run.
-- WITHOUT ROWID is efficient for composite PK tables in SQLite.
-------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS metrics (
    run_id  INTEGER NOT NULL,
    name    TEXT    NOT NULL,
    value   REAL    NOT NULL,
    PRIMARY KEY (run_id, name),
    FOREIGN KEY (run_id) REFERENCES run(id) ON DELETE CASCADE
)   WITHOUT ROWID;  

-- -------------------------------------------------------------------------------------
-- Table: timeseries
-- Sampled values over time for each run.
-- Composite PK (run_id, t) uniquely identifies a sample time within a run.
-- -------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS timeseries (
    run_id  INTEGER NOT NULL,
    t       REAL    NOT NULL,
    value   REAL    NOT NULL, 
    PRIMARY KEY (run_id, t),
    FOREIGN KEY (run_id) REFERENCES runs(id) ON DELETE CASCADE 
)   WITHOUT ROWID;

COMMIT;

-- End of 00_init.sql