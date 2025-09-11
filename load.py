"""
load.py - Seed synthetic data for the Simulation Database Demo.

What this script does
---------------------
- Connects to SQLite (defaults to ./data/simdb/sqlite).
- Optionally wipes existing rows (default) so counts are reproducible.
- Inserts ~N runs with math-flavored JSON params (d, v, dt, nsteps, x0).
- Generates a per-run time series with a simple model:
    value(t) = x0 * exp(-d*t) + v*t + 0.1*sin(2 * pi * f * t) + noise
- Computes 3 scalar metrics per run and writes them to `metrics`:
    * rmse  : RMSE vs the linear tread v*t
    * max_T : max value over the time series
    * final : final value at last time step
- Leaves the DB ready for saved SQL queries and EXPLAIN plans.

Usage
-----
# wipe & seed 200 runs into the default DB
python load.py

# customize
python load.py --db data/simdb.sqlite --runs 300 --seed 7 --append
"""

from __future__ import annotations

import argparse
import json
import math
import os
import random
import sqlite3 
from datetime import datetime, timedelta, timezone
from typing import Dict, List, Tuple

# ---- Helpers: time & RNG ----

def utc_iso(dt: datetime) -> str:
    """ Return an ISO 8601 UTC timestamp like '2025-09-11T14:30:00z' (seconds precision)"""
    return dt.astimezone(timezone.utc).replace(microsecond=0).isoformat().replace("+00:00", "Z")

def make_rng(seed: int | None) -> random.Random:
    """Deterministic RNG"""
    rng = random.Random()
    rng.seed(seed if seed is not None else 42)
    return rng

# ---- Data model choices (synthetic but mathy) ----

def sample_params(rng: random.Random) -> Dict[str, float | int]:
    """
    Draw a config reminiscent of simple diffusion/advection settings:
    - d         : diffusion coefficient in ~[0.01, 0.5] (log-uniform)
    - v         : advection velocity in ~[-1.0, 1.0] (uniform)
    - dt        : time step from {0.05, 0.1, 0.2}
    - nsteps    : integer ~[100, 120] (number of steps; ~100-120 samples)
    - x0        : initial "state" amplitude N(0, 1)
    - f         : frequency for a small sinusoidal component in ~[0.2, 1.0]
    """
    # Log-uniform for d
    d = 10 ** rng.uniform(math.log10(0.01), math.log10(0.5))
    v = rng.uniform(-1.0, 1.0)
    dt = rng.choice([0.05, 0.1, 0.2])
    nsteps = rng.randint(100, 120)
    x0 = rng.gauss(0.0, 1.0)
    f = rng.uniform(0.2, 1.0)
    return {"d": d, "v": v, "dt": dt, "nsteps": nsteps, "x0": x0, "f": f}

def generate_series(params: Dict[str, float | int], rng: random.Random) -> Tuple[List[Tuple[float, float]], Dict[str, float]]:
    """
    Produce (t, value) samples and per-run metrics.

    value(t) = x0 * exp(-d*t) + v*t + 0.1*sin(2 pi f t) + eps, eps~ N(0, omega^2)
    Metrics:
        - rmse      : sqrt(mean((value - v*t)^2))
        - max_T     : max(value)
        - final     : value at last t
    """
    d = float(params["d"])
    v = float(params["v"])
    dt = float(params["dt"])
    nsteps = int(params["nsteps"])
    x0 = float(params["x0"])
    f = float(params["f"])

    sigma = 0.05    # noise std dev

    series: List[Tuple[float, float]] = []
    sum_sq_err = 0.0
    vmax = -float("inf")
    last_val = 0.0

    for i in range(nsteps + 1):  # include t = 0 and t = nsteps*dt
        t = i * dt
        trend = v * t
        signal = x0 * math.exp(-d * t) + 0.1 * math.sin(2.0 * math.pi * f * t)
        eps = rng.gauss(0.0, sigma)
        val = signal + trend + eps

        series.append((t, val))

        # accumulate for metrics
        err = val - trend  # deviation from linear trend
        sum_sq_err += err * err
        if val > vmax:
            vmax = val
        last_val = val

    rmse = math.sqrt(sum_sq_err / len(series))
    metrics = {"rmse": rmse, "max_T": vmax, "final": last_val}
    return series, metrics

# -------- SQLite I/O ----------------------------------------------------------

def ensure_fk(conn: sqlite3.Connection) -> None:
    """Enforce foreign keys for this connection (SQLite needs this per-connection)."""
    conn.execute("PRAGMA foreign_keys = ON;")


def wipe_tables(conn: sqlite3.Connection) -> None:
    """
    Remove existing data for a fresh seed. Deleting from `runs` cascades to
    `metrics` and `timeseries` because of ON DELETE CASCADE.
    """
    ensure_fk(conn)
    conn.execute("DELETE FROM runs;")


def insert_run(conn: sqlite3.Connection, created_at: str, sim: str, params: Dict[str, float | int]) -> int:
    """Insert a row into runs and return the new run_id."""
    cur = conn.execute(
        "INSERT INTO runs (created_at, sim, params_json) VALUES (?, ?, ?);",
        (created_at, sim, json.dumps(params)),
    )
    return int(cur.lastrowid)


def insert_metrics(conn: sqlite3.Connection, run_id: int, metrics: Dict[str, float]) -> None:
    """Insert (run_id, name, value) rows into `metrics`."""
    rows = [(run_id, name, float(val)) for name, val in metrics.items()]
    conn.executemany("INSERT INTO metrics (run_id, name, value) VALUES (?, ?, ?);", rows)


def insert_timeseries(conn: sqlite3.Connection, run_id: int, series: List[Tuple[float, float]]) -> None:
    """Bulk insert (run_id, t, value) rows into `timeseries`."""
    rows = [(run_id, float(t), float(val)) for (t, val) in series]
    conn.executemany("INSERT INTO timeseries (run_id, t, value) VALUES (?, ?, ?);", rows)


def check_schema(conn: sqlite3.Connection) -> None:
    """Fail early if required tables are missing."""
    required = {"runs", "metrics", "timeseries"}
    present = {
        r[0]
        for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table';").fetchall()
    }
    missing = required - present
    if missing:
        raise RuntimeError(
            f"Missing tables: {sorted(missing)}. "
            "Run: sqlite3 data/simdb.sqlite < sql/sqlite/00_init.sql"
        )

# -------- Seeding logic -------------------------------------------------------

SIM_CHOICES = ("advection", "reaction", "benchmark")

def seed(conn: sqlite3.Connection, n_runs: int, seed: int | None, append: bool) -> Tuple[int, int, int]:
    """
    Populate runs, metrics, timeseries.
    Returns (num_runs, num_metrics, num_timeseries) inserted.
    """
    rng = make_rng(seed)
    ensure_fk(conn)
    check_schema(conn)

    if not append:
        wipe_tables(conn)

    # Spread created_at across the past ~72 hours for realism
    now = datetime.now(timezone.utc)
    created_base = now - timedelta(hours=72)

    num_runs = 0
    num_metrics = 0
    num_ts = 0

    # Use a single transaction for speed and atomicity
    with conn:
        for _ in range(n_runs):
            sim = rng.choice(SIM_CHOICES)
            params = sample_params(rng)

            # Jitter creation times so ORDER BY created_at has meaning
            offset_hours = rng.uniform(0.0, 72.0)
            created_at = utc_iso(created_base + timedelta(hours=offset_hours))

            run_id = insert_run(conn, created_at, sim, params)

            series, m = generate_series(params, rng)
            insert_timeseries(conn, run_id, series)
            insert_metrics(conn, run_id, m)

            num_runs += 1
            num_metrics += len(m)
            num_ts += len(series)

    return num_runs, num_metrics, num_ts

# -------- CLI -----------------------------------------------------------------

def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Seed synthetic simulation data into SQLite.")
    p.add_argument("--db", default="data/simdb.sqlite", help="Path to SQLite database file.")
    p.add_argument("--runs", type=int, default=200, help="Number of runs to insert.")
    p.add_argument("--seed", type=int, default=42, help="RNG seed for reproducibility.")
    p.add_argument("--append", action="store_true", help="Append instead of wiping existing rows.")
    return p.parse_args()


def main() -> None:
    args = parse_args()

    # Make sure the directory for the DB exists (e.g., ./data)
    os.makedirs(os.path.dirname(args.db) or ".", exist_ok=True)

    # Connect using sqlite3; we keep default isolation and manage transactions via `with conn:`
    conn = sqlite3.connect(args.db)
    try:
        r, m, ts = seed(conn, n_runs=args.runs, seed=args.seed, append=args.append)
    finally:
        conn.close()

    print(f"Seed complete: runs={r}, metrics={m}, timeseries={ts}")


if __name__ == "__main__":
    main()