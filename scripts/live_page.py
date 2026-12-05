#!/usr/bin/env python3
"""Page live pour la video : results/live.html, regeneree toutes les 2 s.
Elle se recharge toute seule dans le navigateur (aucun clic, rien ne bloque).

Montre l'algo en cours, sa courbe de latence qui se dessine a cote des algos deja passes,
la part de backend3 et la repartition des 10 dernieres secondes.
Lancee automatiquement par scripts/video.sh ; a la main : python3 scripts/live_page.py
"""
import json
import os
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import plot  # noqa: E402  (memes calculs et memes couleurs que la page finale)

RES = plot.RES
OUT = RES / "live.html"
REFRESH = 2


def read_json(path, default=None):
    try:
        return json.loads(path.read_text())
    except Exception:
        return default


def current_requests(cur):
    since = datetime.fromtimestamp(cur["start"], tz=timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    try:
        out = subprocess.run(["docker", "compose", "logs", "--no-log-prefix", "--since", since, "nginx"],
                             cwd=plot.ROOT, capture_output=True, text=True, timeout=10).stdout
    except Exception:
        return []
    names = plot.read_names(RES / f"{cur['algo']}-backends.txt")
    return plot.parse_requests(out.split("\n"), names)


def render():
    cur = read_json(RES / "current.json")
    phase = (RES / "phase.txt").read_text().strip() if (RES / "phase.txt").exists() else ""
    now = time.time()
    lat, share, header, dist_html = [], [], "", ""
    maxes = []

    done = [a for a in plot.ORDER if (RES / f"{a}-nginx.log").exists()
            and not (cur and cur.get("algo") == a and cur.get("status") == "running")]
    for a in done:
        d = plot.load(a)
        lat.append({"algo": a, "points": [{"rate": p["rate"], "v": p["p95"]} for p in d["series"]]})
        share.append({"algo": a, "points": [{"rate": p["rate"], "v": p["share3"]} for p in d["series"]]})
        maxes.append(d["meta"]["max"])

    if cur and cur.get("status") == "running":
        meta = {"start_rate": cur["start_rate"], "max": cur["max"], "duration": cur["duration"]}
        maxes.append(cur["max"])
        dur = plot.duration_s(cur["duration"])
        elapsed = max(0.0, now - cur["start"])
        rate_now = cur["start_rate"] + (cur["max"] - cur["start_rate"]) * min(elapsed, dur) / dur
        reqs = current_requests(cur)
        series = plot.make_series(reqs, meta, t0=cur["start"], upto=elapsed)
        lat.append({"algo": cur["algo"], "points": [{"rate": p["rate"], "v": p["p95"]} for p in series]})
        share.append({"algo": cur["algo"], "points": [{"rate": p["rate"], "v": p["share3"]} for p in series]})
        pct = min(100, 100 * elapsed / dur)
        header = (f'<div class="now"><span class="dot" style="background:{plot.COLORS.get(cur["algo"], "#444")}"></span>'
                  f'En cours : <b>{plot.esc(cur["algo"])}</b> · trafic envoyé ≈ <b>{rate_now:.0f} req/s</b>'
                  f' · {min(elapsed, dur):.0f} s / {dur:.0f} s</div>'
                  f'<div class="bar"><div style="width:{pct:.0f}%"></div></div>')
        recent = [r for r in reqs if r[0] >= now - 12]
        if recent:
            counts = {b: sum(1 for r in recent if r[1] == b) for b in ("backend1", "backend2", "backend3")}
            tot = sum(counts.values()) or 1
            dist_html = '<h2>Répartition des 10 dernières secondes</h2>' + "".join(
                f'<div class="dist"><span class="dname">{b}</span><span class="dbar">'
                f'<span style="width:{100*n/tot:.0f}%;background:{plot.COLORS.get(cur["algo"], "#444")}"></span></span>'
                f'<span class="dval">{100*n/tot:.0f} %</span></div>' for b, n in counts.items())
    elif cur and cur.get("status") == "done" and phase.startswith("Algorithme"):
        header = f'<div class="now">Test <b>{plot.esc(cur["algo"])}</b> terminé · passage au suivant…</div>'
    if phase:
        header = f'<div class="phase">{plot.esc(phase)}</div>' + header

    meta_max = max(maxes) if maxes else 1500
    charts = ""
    if lat:
        charts = (plot.line_chart(lat, "Latence p95 pendant la montée en charge", "Latence p95 (ms, échelle log)",
                                  True, 1, 10000, [1, 10, 100, 1000, 10000], ref=(100, "100 ms"),
                                  highlight=cur.get("algo") if cur else None, xmax=meta_max)
                  + plot.line_chart(share, "Part du trafic envoyée à backend3 (le plus faible)", "Part de backend3 (%)",
                                    False, 0, 100, [0, 20, 33, 50, 80, 100], ref=(33.3, "un tiers"),
                                    highlight=cur.get("algo") if cur else None, xmax=meta_max))
    page = f"""<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8">
<meta http-equiv="refresh" content="{REFRESH}"><title>Live - répartition de charge</title>
<style>
body{{font-family:system-ui,sans-serif;max-width:960px;margin:16px auto;padding:0 16px;color:#222}}
h1{{font-size:20px;margin:0 0 8px}} h2{{font-size:16px;margin:18px 0 4px}}
.phase{{font-size:15px;color:#555;margin-bottom:4px}} .now{{font-size:18px;margin:4px 0}}
.dot{{display:inline-block;width:12px;height:12px;border-radius:50%;margin-right:8px}}
.bar{{height:6px;background:#eee;border-radius:3px;margin:6px 0 4px}} .bar div{{height:6px;background:#2f6fdb;border-radius:3px}}
.chart{{width:100%;height:auto}} .grid{{stroke:#e6e6e6}} .ref{{stroke:#999;stroke-dasharray:5 4}}
.tick{{font-size:12px;fill:#666}} .axis{{font-size:13px;fill:#444}} .legend{{font-size:13px;fill:#222}} .reflabel{{font-size:12px;fill:#777}}
.dist{{display:flex;align-items:center;gap:10px;margin:4px 0;font-size:14px}} .dname{{width:80px}}
.dbar{{flex:1;height:16px;background:#f0f0f0;border-radius:3px;overflow:hidden}} .dbar span{{display:block;height:16px}}
.dval{{width:50px;text-align:right}}
</style></head><body>
<h1>Répartition de charge nginx · 3 instances, backend3 deux fois moins puissant</h1>
{header or '<div class="now">En attente du premier test…</div>'}
{dist_html}
{charts}
</body></html>"""
    tmp = OUT.with_suffix(".tmp")
    tmp.write_text(page, encoding="utf-8")
    os.replace(tmp, OUT)


def main():
    RES.mkdir(exist_ok=True)
    once = "--once" in sys.argv
    while True:
        try:
            render()
        except Exception as e:  # la page live ne doit jamais arreter la demo
            print(f"live_page: {e}", file=sys.stderr)
        if once:
            break
        time.sleep(REFRESH)


if __name__ == "__main__":
    main()
