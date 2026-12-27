"""Cloud SQLite query-only microbenchmark, never a phone/user-interface result."""
import json
import math
import pathlib
import platform
import sqlite3
import tempfile
import time

from fnd03_sqlite_schema import SCHEMA, SCOPE_A, connect, search, seed


def percentile(values, fraction):
    ordered = sorted(values)
    return ordered[math.ceil(len(ordered) * fraction) - 1]


def run(count):
    with tempfile.TemporaryDirectory() as temp:
        db = connect(pathlib.Path(temp) / 'bench.sqlite')
        try:
            db.executescript(SCHEMA.read_text(encoding='utf-8'))
            seed(db, SCOPE_A, count)
            queries = ('ກາເຟ', 'กาแฟ', 'coFfee', 'fixture-0000', 'fixture-9999')
            for query in queries * 10:
                search(db, SCOPE_A, query)
            timing = []
            for query in queries * 40:
                start = time.perf_counter_ns()
                search(db, SCOPE_A, query)
                timing.append((time.perf_counter_ns() - start) / 1_000_000)
            return dict(products=count, samples=len(timing), warmup=50,
                        p50_ms=round(percentile(timing, .50), 3),
                        p95_ms=round(percentile(timing, .95), 3),
                        p99_ms=round(percentile(timing, .99), 3))
        finally:
            db.close()


if __name__ == '__main__':
    print(json.dumps({'boundary': 'SQLite query + fetch only; not Flutter, render, or phone',
                      'platform': platform.platform(), 'sqlite': sqlite3.sqlite_version,
                      'runs': [run(157), run(5000)]}, ensure_ascii=False, indent=2))
