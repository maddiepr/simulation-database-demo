# Simulation Database Demo (SQLite + SQL + Python)

A compact, recruiter-ready demo that showcases **schema design**, **analytical SQL**, **indexing**, and **query planning** on a synthetic simulation database. Built to be a simple example, with clear room to grow. Audience: **Data Science** and **R&D** recruiters; emphasis on a **mathematical modeling** flavor.

---

## Why this project exists 

- **Modeling mindset:** schema mirrors a simulation lifecycle: run config -> scalar metrics -> time series.
- **Analytical SQL:** window functions, JSON param extraction, and metric pivots.
- **Performance intuition:** before/after **EXPLAIN** with index speedups.
- **Pragmatic tooling:** SQLite first (portable), with a path to expand to Postgres + SQLAlchemy + pandas path.

---

## Stack

- **Core:** SQLite (JSON1 + window functions), SQL scripts, tiny Python `load.py`
- **Optional Plus:** PostgreSQL + SQLAlchemy Core + pandas (kept optional so the simple example core stays focused)

--- 

## Project Structure

```text
simulation-database-demo
├─ data/
    └─ simdb.sqlite
├─ sql/
    ├─ sqlite/
        ├─ 00_init.sql
        ├─ 01_indexes.sqp
        └─ queries/
            ├─ q1_topk_metric_by_config.sql
            ├─ q2_agg_by_param_bucket.sql
            ├─ q3_timeseries_rolling_avg.sql
            ├─ q4_runs_metrics_pivot.sql
            └─ q5_slow_vs_indexed.sql
    └─ postgres/
├─ load.py                       # reads DATABASE_URL; defaults to sqlit:///data/simdb.sqlite
├─ tests/
    └─ test_queries.py
├─ docs/
    ├─ schema.png
    └─ explain/
├─ .gitignore
├─ LICENSE
└─ README.md
```

---

## Schema (concept)

The primary schema is defined as follows:
- **runs**: one row per simulation run; `params_json` validated via `json_valid` (SQLite)
- **metrics**: named scalar outputs per run (e.g., `rmse`, `max_T`, `final_val`).
- **timeseries**: sampled values over time per run; PK `(run_id, t)`.

**Indices (applied after the "sloq query" demo):**
- `metrics(name, value DESC)` - fast top-k by metric.
- `runs(sim, created_at)` - efficient filtering/ranging.
- `timeseries(run_id, t)` - supports ordered windows.

---

## Quickstart

> Copy-paste friendly

### 1) Create DB and tables
```bash
mkdir -p data
sqlite3 data/simdb.sqlite < sql/sqlite/00_init.sql
```

### 2) Seed ~200 synthetic runs
```bash
python3 load.py
```

### 3) Inspect counts (optional)
```bash
sqlite3 data/simdb.sqlite "SELECT COUNT(*) FROM runs;
SELECT COUNT(*) FROM metrics;
SELECT COUNT(*) FROM timeseries;
```

### 4) Run the analytical queries
```bash
#Q1: Top-k metric by config
sqlite3 -cmd ".headers on" -cmd ".mode table" data/simdb.sqlite ".read sql/sqlite/queries/q1_topk_metric_by_config.sql"

#Q2: Aggregation by parameter bucket (via json_extract)
sqlite3 -cmd ".headers on" -cmd ".mode table" data/simdb.sqlite ".read sql/sqlite/queries/q2_agg_by_param_bucket.sql"

#Q3: Rolling average on timeseries (window fn)
sqlite3 -cmd ".headers on" -cmd ".mode table" data/simdb.sqlite ".read sql/sqlite/queries/q3_timeseries_rolling_avg.sql"

# Q4: Pivot metrics by name (runs -> wide view)
sqlite3 -cmd ".headers on" -cmd ".mode table" data/simdb.sqlite ".read sql/sqlite/queries/q4_runs_metrics_pivot.sql"

# Q5: Slow vs indexed comparison (run once before, once after indexes)
sqlite3 -cmd ".headers on" -cmd ".mode table" data/simdb.sqlite ".read sql/sqlite/queries/q5_slow_vs_indexed.sql"
```

---

### 5) Capture EXPLAIN plans (before and after indexes)

**Before indexes:**
```bash
sqlite3 data/simdb.sqlite "EXPLAIN QUERY PLAN $(cat sql/sqlite/queries/q5_slow_vs_indexed.sql)" > docs/explain/q5_sqlite_before.txt
```

**Apply indexes:**

```bash
sqlite3 data/simdb.sqlite < sql/sqlite/01_indexes.sql
```

**After indexes:**
```bash
sqlite3 data/simdb.sqlite "EXPLAIN QUERY PLAN $(cat sql/sqlite/queries/q5_slow_vs_indexed.sql)" > docs/explain/q5_sqlite_after.txt
```

*Tip (Windows PowerShell)* use `$(Get-Content file.sql -Raw)` instead of `$(cat file.sql)`.

---

## The five saved queries

1. **Top-k metric by config** - e.g., top 100 `rmse` within `sim='advection'` and parameter ranges via `json_extract`.
2. **Aggregation by parameter bucket** - bucket by a JSON param (e.g., `d`, `v`) and compute aggregates.
3. **Window function (rolling avg) on timeseries** - `AVG(value) OVER (PARTITION BY run_id ORDER BY t ROWS BETWEEN X PRECEDING AND CURRENT ROW)`.
4. **Join runs -> metric pivot** - wide view with columns like `rmse`, `max_T`, `final_val` (conditional aggregates).
5. **"Slow" query + indexed speedup** - compare EXPLAIN **before/after** applying indices.

---

## Results Snapshot

FILL IN

--- 

## Tests (fast sanity)

`tests/test_queries.py` asserts:
- **Row counts/ranges** (~200 runs; metrics >= runs; timeseries >> metrics).
- **Non-empty** outputs for all five queries.
- **Value sanity** (e.g., rolling average variance <= raw variance for a sample run).

Run:
```bash
python -m pytest -q
```

---

## Three takeaways (for reviewers)

1. **Analytical SQL fluency** on normalized + JSON configs.
2. **Performance intuition** via index-aware EXPLAIN deltas.
3. **Portability** - SQLite first; optional Postgres mirrors same patterns.

---

<details>
    <summary><strong>Optional Plus: PostgreSQL + SQLAlchemy + pandas</strong> (click to expand)</summary>

### Why include
Some organizations prefer Postgres, JSONB, and Python data tooling. This optional path mirrors the SQLite core with minimal changes.

### Requirements (extras)

```bash
sqlalchemy
pandas
psycopg2-binary # only if using Postgre SQL
ploty           # only after chart is added
```

### Quickstart (Postgres)

```bash
# 1) Create DB and load schema
createdb simdb_demo
psql -d simdb_demo -f sql/postgres/00_init.sql

# 2) Seed via SQLAlchemy to Postgres
export DATABASE_URL = "postgressql+psycopg2://USER::PASS@localhost:5432/simdb_demo"
python3 load.py

# 3) Compare EXPLAIN (ANALYZE) before/after indexes
psql -d simdb_demo -f sql/postgres/queries/q5_slow_vs_indexed.sql
psql -d simdb_demo -c "EXPLAIN (ANALYZE, BUFFERS) $(cat sql/postgres/queries/q5_slow_vs_indexed.sql)" \
  > docs/explain/q5_pg_before.txt
psql -d simdb_demo -f sql/postgres/01_indexes.sql
psql -d simdb_demo -c "EXPLAIN (ANALYZE, BUFFERS) $(cat sql/postgres/queries/q5_slow_vs_indexed.sql)" \
  > docs/explain/q5_pg_after.txt
```

### SQLite vs Postgres notes

- **Params:** SQLite uses JSON1 (`json_extract`); Postgres uses **JSONB** (`->>`), optional **GIN** index.
- **Indices:** BTREE on `(sim, created_at)` in both.
- **Loader:** `load.py` reads `DATABASE_URL` (defaults to `sqlite:///data/simdb.sqlite`).
</details>```

---

## Next steps

- **Materialized view (SQLite-style):** precompute a pivot or bucketed summary table.
- **Tiny Plotly chart:** one timeseries + rolling average.
- **Schema versioning:** `PRAGMA user_version` + short migration note.

---

## Environment 

- Python >= 3.10
- SQLite >= 3.35 (JSON1 + window functions available in modern builds)
- Postgres >= 14 (optional)

```bash
# Core
sqlite3
pytest
# Optional test
sqlachemy
pandas
psycopg2-binary
```