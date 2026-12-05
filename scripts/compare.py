#!/usr/bin/env python3
"""Tableau comparatif des 6 algos a partir de results/<algo>.json (k6 --summary-export) et results/<algo>-distribution.txt.
Ecrit results/comparaison.md et results/comparaison.csv."""
import csv
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "results"
ORDER = ["round_robin", "least_conn", "ip_hash", "random_least_conn", "least_conn_weighted", "hybrid"]
BACKENDS = ["backend1", "backend2", "backend3"]


def distribution(algo):
    f = RES / f"{algo}-distribution.txt"
    pct = {b: None for b in BACKENDS}
    if f.exists():
        for line in f.read_text().splitlines():
            parts = line.split()
            if len(parts) >= 3 and parts[0] in pct:
                pct[parts[0]] = float(parts[2])
    return pct


def fmt(x, nd=0):
    return "-" if x is None else f"{x:.{nd}f}"


rows = []
for algo in ORDER + sorted(p.stem for p in RES.glob("*.json") if p.stem not in ORDER and "-" not in p.stem):
    f = RES / f"{algo}.json"
    if not f.exists():
        continue
    doc = json.loads(f.read_text())
    if "metrics" not in doc:      # ex. results/current.json (etat de la page live)
        continue
    m = doc["metrics"]
    get = lambda name, stat: (m.get(name) or {}).get(stat)
    failed = get("http_req_failed", "value")
    dist = distribution(algo)
    rows.append({
        "algo": algo,
        "req/s": fmt(get("http_reqs", "rate"), 1),
        "lat. moy (ms)": fmt(get("http_req_duration", "avg")),
        "p95 (ms)": fmt(get("http_req_duration", "p(95)")),
        "p99 (ms)": fmt(get("http_req_duration", "p(99)")),
        "p95 /feed (ms)": fmt(get("http_req_duration{name:feed}", "p(95)")),
        "erreurs (%)": fmt(None if failed is None else 100 * failed, 2),
        "abandonnees": str(get("dropped_iterations", "count") or 0),
        **{f"{b} (%)": fmt(dist[b], 1) for b in BACKENDS},
    })

if not rows:
    raise SystemExit("Aucun resultat dans results/ (lancer d'abord scripts/run-all.sh)")

cols = list(rows[0].keys())
md = ["| " + " | ".join(cols) + " |", "|" + "|".join("---" for _ in cols) + "|"]
md += ["| " + " | ".join(r[c] for c in cols) + " |" for r in rows]
(RES / "comparaison.md").write_text("\n".join(md) + "\n")
with open(RES / "comparaison.csv", "w", newline="") as fh:
    w = csv.DictWriter(fh, fieldnames=cols)
    w.writeheader()
    w.writerows(rows)

print("\n".join(md))
print(f"\n-> {RES / 'comparaison.md'}  et  {RES / 'comparaison.csv'}")
