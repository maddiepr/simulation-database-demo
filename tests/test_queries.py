# tests/test_queries.py
"""
Sanity tests for the Simulation Database Demo (SQLite).

What these tests cover
----------------------
- Schema presence: required tables exist.
- Data scale: basic row-count sanity (~200 runs; metrics >= runs*3; timeseries >> runs).
- Saved queries q1..q5: return non-empty, sensible outputs and sorted orders where expected.
- Simple statistical check: rolling average should not increase variance (q3).

How to run
----------
# After creating tables and seeding (~200 runs):
#   sqlite3 data/simdb.sqlite < sql/sqlite/00_init.sql
#   python load.py
python -m pytest -q
"""

from __future__ import annotations

import pathlib
import sqlite3
from statistics import mean

# ---- Paths -------------------------------------------------------------------

ROOT = pathlib.Path(__file__).resolve().parents[1]
DB_PATH = ROOT / "data" / "simdb.sqlite"
SQL_DIR = ROOT / "sql" / "sqlite"
QDIR = SQL_DIR / "queries"

# ---- Helpers -----------------------------------------------------------------


def connect_sqlite(db_path: pathlib.Path) -> sqlite3.Connection:
    """Open a SQLite connection with row access by name (sqlite3.Row)."""
    if not db_path.exists():
        raise RuntimeError(
            f"Database not found at {db_path}. "
            "Did you run: sqlite3 data/simdb.sqlite < sql/sqlite/00_init.sql && python load.py ?"
        )
    conn = sqlite3.connect(str(db_path))
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON;")
    return conn


def run_sql_file(conn: sqlite3.Connection, path: pathlib.Path):
    """
    Execute a SQL file that contains a single SELECT (possibly with CTEs).
    Returns (column_names, rows).
    """
    sql = path.read_text(encoding="utf-8")
    cur = conn.execute(sql)
    rows = cur.fetchall()
    cols = [d[0] for d in cur.description]
    return cols, rows


def variance(xs: list[float]) -> float:
    """Population variance (no Bessel correction)."""
    if not xs:
        return 0.0
    mu = mean(xs)
    return sum((x - mu) ** 2 for x in xs) / len(xs)


# ---- Tests -------------------------------------------------------------------


def test_schema_tables_exist():
    conn = connect_sqlite(DB_PATH)
    with conn:
        names = {r["name"] for r in conn.execute(
            "SELECT name FROM sqlite_master WHERE type='table';"
        )}
    conn.close()
    assert {"runs", "metrics", "timeseries"} <= names, f"Missing tables: { {'runs','metrics','timeseries'} - names }"


def test_counts_reasonable():
    """
    We seeded ~200 runs; each run has 3 metrics and ~100–120 time points.
    We assert broad ranges so this stays stable even if generation changes slightly.
    """
    conn = connect_sqlite(DB_PATH)
    with conn:
        runs = conn.execute("SELECT COUNT(*) AS c FROM runs").fetchone()["c"]
        mets = conn.execute("SELECT COUNT(*) AS c FROM metrics").fetchone()["c"]
        ts = conn.execute("SELECT COUNT(*) AS c FROM timeseries").fetchone()["c"]

    conn.close()

    # Runs: at least ~150 (target 200 by default)
    assert runs >= 150, f"Expected >=150 runs, got {runs}"

    # Metrics: 3 per run exactly in our loader
    assert mets >= runs * 3, f"Expected at least 3 metrics per run, got {mets} for {runs} runs"

    # Timeseries: ~ >= 100 per run
    assert ts >= runs * 90, f"Expected timeseries >> runs, got ts={ts}, runs={runs}"


def test_q1_topk_metric_by_config_nonempty_and_sorted():
    conn = connect_sqlite(DB_PATH)
    cols, rows = run_sql_file(conn, QDIR / "q1_topk_metric_by_config.sql")
    conn.close()

    assert rows, "q1 returned no rows"
    assert "metric_value" in cols, "q1 expected column 'metric_value'"

    # Check descending order by metric_value
    vals = [row["metric_value"] for row in rows]
    assert vals == sorted(vals, reverse=True), "q1 not sorted by metric_value DESC"

    # Top-k should not be absurdly large (template default k=10 or 20)
    assert len(rows) <= 100, f"q1 unexpectedly returned {len(rows)} rows"


def test_q2_buckets_nonempty_and_ordered():
    conn = connect_sqlite(DB_PATH)
    cols, rows = run_sql_file(conn, QDIR / "q2_agg_by_param_bucket.sql")
    conn.close()

    assert rows, "q2 returned no rows"
    for col in ("bucket_lo", "bucket_hi", "runs_in_bucket", "avg_metric"):
        assert col in cols, f"q2 expected column '{col}'"

    # Verify buckets are in ascending order and disjoint (lo < hi)
    los = [row["bucket_lo"] for row in rows]
    his = [row["bucket_hi"] for row in rows]
    assert all(l < h for l, h in zip(los, his)), "q2 bucket bounds invalid (lo !< hi)"
    assert los == sorted(los), "q2 buckets not ordered by bucket_lo ASC"


def test_q3_rolling_avg_variance_reduction():
    """
    For the selected run(s), the rolling average should not increase variance
    compared to the raw series. We test on the first run present in the result.
    """
    conn = connect_sqlite(DB_PATH)
    cols, rows = run_sql_file(conn, QDIR / "q3_timeseries_rolling_avg.sql")
    conn.close()

    assert rows, "q3 returned no rows"
    for col in ("run_id", "raw_value", "rolling_avg"):
        assert col in cols, f"q3 expected column '{col}'"

    # Group by the first run_id encountered
    first_run = rows[0]["run_id"]
    raw = [r["raw_value"] for r in rows if r["run_id"] == first_run]
    roll = [r["rolling_avg"] for r in rows if r["run_id"] == first_run]

    # Non-empty sanity
    assert len(raw) > 5 and len(roll) == len(raw), "q3 series too short or mismatched lengths"

    v_raw = variance(raw)
    v_roll = variance(roll)
    assert v_roll <= v_raw + 1e-9, f"q3 rolling_avg variance not reduced: raw={v_raw:.6g}, roll={v_roll:.6g}"


def test_q4_pivot_has_rows_and_metrics_columns():
    conn = connect_sqlite(DB_PATH)
    cols, rows = run_sql_file(conn, QDIR / "q4_runs_metrics_pivot.sql")
    conn.close()

    assert rows, "q4 returned no rows"
    for col in ("rmse", "max_T", "final"):
        assert col in cols, f"q4 expected pivoted metric column '{col}'"

    # At least some rows should have non-null metrics
    assert any(
        (row["rmse"] is not None) or (row["max_T"] is not None) or (row["final"] is not None)
        for row in rows
    ), "q4 pivot produced only NULL metrics"


def test_q5_topk_nonempty_and_sorted_desc():
    conn = connect_sqlite(DB_PATH)
    cols, rows = run_sql_file(conn, QDIR / "q5_slow_vs_indexed.sql")
    conn.close()

    assert rows, "q5 returned no rows"
    assert "metric_value" in cols, "q5 expected column 'metric_value'"

    vals = [row["metric_value"] for row in rows]
    assert vals == sorted(vals, reverse=True), "q5 not sorted by metric_value DESC"
