#!/usr/bin/env python3
"""Courbes finales de la campagne : results/resultats.html (s'ouvre dans le navigateur).

Lit, pour chaque algo teste avec scripts/demo.sh :
  results/<algo>.json            resume k6 (debit, p95, abandons, erreurs)
  results/<algo>-nginx.log       une ligne par requete (horodatage, instance, temps)
  results/<algo>-backends.txt    IP -> nom du backend
  results/<algo>-meta.json       parametres de la montee en charge

Aucune dependance : python3 standard uniquement.
Usage : python3 scripts/plot.py
"""
import html
import json
import re
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "results"
ORDER = ["round_robin", "least_conn", "ip_hash", "random_least_conn", "least_conn_weighted", "hybrid"]
COLORS = {  # une couleur fixe par algo, la meme dans tous les graphiques
    "round_robin": "#d9534f", "ip_hash": "#8c8c8c", "least_conn": "#2f6fdb",
    "random_least_conn": "#7aa6f0", "least_conn_weighted": "#1f9d8b", "hybrid": "#8e44ad",
}
BUCKET = 5.0  # secondes par point de courbe
LINE = re.compile(r't=([\d.]+) \S+ "(\S+) (\S+)[^"]*" (\d{3}) upstream=(\S+) rt=([\d.]+)')


def duration_s(d):
    d = str(d).strip()
    if d.endswith("ms"):
        return float(d[:-2]) / 1000
    if d.endswith("m"):
        return float(d[:-1]) * 60
    if d.endswith("s"):
        return float(d[:-1])
    return float(d)


def p95(values):
    if not values:
        return None
    v = sorted(values)
    return v[min(len(v) - 1, int(round(0.95 * (len(v) - 1))))]


def load(algo):
    out = {"algo": algo}
    f = RES / f"{algo}.json"
    if f.exists():
        m = json.loads(f.read_text()).get("metrics", {})
        get = lambda n, s: (m.get(n) or {}).get(s)
        out.update(rps=get("http_reqs", "rate"), p95=get("http_req_duration", "p(95)"),
                   dropped=get("dropped_iterations", "count") or 0,
                   errors=100 * (get("http_req_failed", "value") or 0))
    meta = {"start_rate": 50, "max": 1500, "duration": "90s"}
    if (RES / f"{algo}-meta.json").exists():
        meta.update(json.loads((RES / f"{algo}-meta.json").read_text()))
    out["meta"] = meta
    names = read_names(RES / f"{algo}-backends.txt")
    log = RES / f"{algo}-nginx.log"
    reqs = parse_requests(log.read_text(errors="replace").split("\n"), names) if log.exists() else []
    out["series"] = make_series(reqs, meta)
    return out


def read_names(path):
    names = {}
    if path.exists():
        for line in path.read_text().split("\n"):
            parts = line.split()
            if len(parts) == 2:
                names[parts[0]] = parts[1]
    return names


def parse_requests(lines, names):
    """Lignes de log nginx -> [(heure d'arrivee, backend, temps en ms)] pour les requetes de l'API."""
    reqs = []
    for line in lines:
        mm = LINE.search(line)
        if not mm or not (mm.group(3).startswith("/feed") or mm.group(3).startswith("/posts")):
            continue
        ip = mm.group(5).split(":")[0]
        rt = float(mm.group(6))
        # nginx horodate la FIN de la requete : on la range a son heure d'ARRIVEE
        reqs.append((float(mm.group(1)) - rt, names.get(ip, ip), rt * 1000))
    return reqs


def make_series(reqs, meta, t0=None, upto=None):
    """Regroupe par tranches de BUCKET secondes : trafic envoye, p95, part de backend3.
    upto = secondes ecoulees (page live) : on ne garde que les tranches terminees."""
    if not reqs:
        return []
    t0 = min(r[0] for r in reqs) if t0 is None else t0
    dur = duration_s(meta["duration"])
    buckets = {}
    for t, backend, rt in reqs:
        if t >= t0:
            buckets.setdefault(int((t - t0) // BUCKET), []).append((backend, rt))
    series = []
    for b in sorted(buckets):
        mid = (b + 0.5) * BUCKET
        if mid > dur or (upto is not None and (b + 1) * BUCKET > upto):
            break
        rows = buckets[b]
        rate = meta["start_rate"] + (meta["max"] - meta["start_rate"]) * mid / dur
        share3 = 100 * sum(1 for be, _ in rows if be == "backend3") / len(rows)
        series.append({"rate": rate, "p95": p95([rt for _, rt in rows]), "share3": share3})
    return series


# ---------- petits outils SVG ----------
def esc(s):
    return html.escape(str(s))


def line_chart(series, title, ylabel, ylog, ymin, ymax, yticks, ref=None, highlight=None, xmax=None):
    W, H, L, R, T, B = 900, 380, 70, 170, 20, 50
    pw, ph = W - L - R, H - T - B
    if xmax is None:
        xmax = max((p["rate"] for s in series for p in s["points"]), default=1500)
        xmax = max(100, round(xmax / 100) * 100)
    import math
    def y(v):
        v = min(max(v, ymin), ymax)
        if ylog:
            return T + ph - (math.log10(v) - math.log10(ymin)) / (math.log10(ymax) - math.log10(ymin)) * ph
        return T + ph - (v - ymin) / (ymax - ymin) * ph
    x = lambda v: L + v / xmax * pw
    g = [f'<svg viewBox="0 0 {W} {H}" class="chart" role="img" aria-label="{esc(title)}">']
    for t in yticks:
        g.append(f'<line x1="{L}" x2="{L+pw}" y1="{y(t):.1f}" y2="{y(t):.1f}" class="grid"/>'
                 f'<text x="{L-8}" y="{y(t)+4:.1f}" text-anchor="end" class="tick">{esc(t)}</text>')
    step = next(st for st in (25, 50, 100, 250, 500, 1000, 2500) if xmax / st <= 8)
    for t in range(0, int(xmax) + 1, step):
        g.append(f'<line x1="{x(t):.1f}" x2="{x(t):.1f}" y1="{T}" y2="{T+ph}" class="grid"/>'
                 f'<text x="{x(t):.1f}" y="{T+ph+18}" text-anchor="middle" class="tick">{t}</text>')
    g.append(f'<text x="{L+pw/2}" y="{H-8}" text-anchor="middle" class="axis">Trafic envoyé par k6 (requêtes/s)</text>')
    g.append(f'<text x="16" y="{T+ph/2}" transform="rotate(-90 16 {T+ph/2})" text-anchor="middle" class="axis">{esc(ylabel)}</text>')
    if ref is not None:
        g.append(f'<line x1="{L}" x2="{L+pw}" y1="{y(ref[0]):.1f}" y2="{y(ref[0]):.1f}" class="ref"/>'
                 f'<text x="{L+6}" y="{y(ref[0])-6:.1f}" class="reflabel">{esc(ref[1])}</text>')
    ly = T + 10
    for s in series:
        pts = [p for p in s["points"] if p["v"] is not None]
        if not pts:
            continue
        d = " ".join(f'{x(p["rate"]):.1f},{y(p["v"]):.1f}' for p in pts)
        c = COLORS.get(s["algo"], "#444")
        sw = 4 if s["algo"] == highlight else 2.5
        g.append(f'<polyline points="{d}" fill="none" stroke="{c}" stroke-width="{sw}"/>')
        g.append(f'<line x1="{L+pw+14}" x2="{L+pw+34}" y1="{ly}" y2="{ly}" stroke="{c}" stroke-width="3"/>'
                 f'<text x="{L+pw+40}" y="{ly+4}" class="legend">{esc(s["algo"])}</text>')
        ly += 22
    g.append("</svg>")
    return f'<h2>{esc(title)}</h2>' + "".join(g)


def bar_chart(rows, key, title, unit, fmt):
    rows = [r for r in rows if r.get(key) is not None]
    if not rows:
        return ""
    W, rh, L = 900, 34, 200
    H = 20 + rh * len(rows)
    vmax = max(r[key] for r in rows) or 1
    g = [f'<svg viewBox="0 0 {W} {H}" class="chart" role="img" aria-label="{esc(title)}">']
    for i, r in enumerate(rows):
        yy = 10 + i * rh
        w = (W - L - 120) * r[key] / vmax
        c = COLORS.get(r["algo"], "#444")
        g.append(f'<text x="{L-10}" y="{yy+18}" text-anchor="end" class="label">{esc(r["algo"])}</text>'
                 f'<rect x="{L}" y="{yy+4}" width="{max(w,1):.1f}" height="20" rx="3" fill="{c}"/>'
                 f'<text x="{L+w+8:.1f}" y="{yy+19}" class="value">{esc(fmt(r[key]))} {esc(unit)}</text>')
    g.append("</svg>")
    return f'<h2>{esc(title)}</h2>' + "".join(g)


def main():
    algos = [a for a in ORDER if (RES / f"{a}.json").exists() or (RES / f"{a}-nginx.log").exists()]
    if not algos:
        raise SystemExit("Aucun resultat dans results/ (lancer d'abord bash scripts/demo.sh <algo>)")
    data = [load(a) for a in algos]
    meta = data[0]["meta"]

    lat = [{"algo": d["algo"], "points": [{"rate": p["rate"], "v": p["p95"]} for p in d["series"]]} for d in data]
    share = [{"algo": d["algo"], "points": [{"rate": p["rate"], "v": p["share3"]} for p in d["series"]]} for d in data]

    parts = [
        line_chart(lat, "Latence p95 au fil de la montée en charge (mesurée par nginx)",
                   "Latence p95 (ms, échelle log)", True, 1, 10000, [1, 10, 100, 1000, 10000],
                   ref=(100, "100 ms")),
        '<p class="note">Chaque point = les requêtes de 5 secondes. Plus une courbe décolle tard, plus '
        "l'algorithme encaisse de trafic avant de saturer.</p>",
        line_chart(share, "Part du trafic envoyée à backend3 (le serveur le plus faible)",
                   "Part de backend3 (%)", False, 0, 100, [0, 20, 33, 50, 80, 100],
                   ref=(33.3, "un tiers")),
        '<p class="note">round_robin reste à un tiers quoi qu\'il arrive ; les algorithmes qui suivent '
        "la charge réduisent la part de backend3 quand il se remplit.</p>",
        bar_chart(data, "rps", "Débit réellement servi", "req/s", lambda v: f"{v:.0f}"),
        bar_chart(data, "p95", "Latence p95 sur tout le test", "ms", lambda v: f"{v:.0f}"),
        bar_chart(data, "dropped", "Requêtes abandonnées (le système ne suivait plus)", "", lambda v: f"{v:.0f}"),
    ]
    page = f"""<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8">
<title>Résultats - répartition de charge</title>
<style>
body{{font-family:system-ui,sans-serif;max-width:960px;margin:24px auto;padding:0 16px;color:#222}}
h1{{font-size:22px;margin-bottom:4px}} h2{{font-size:17px;margin:28px 0 6px}}
.sub{{color:#666;margin-top:0}} .note{{color:#555;font-size:14px;margin:4px 0 0}}
.chart{{width:100%;height:auto}} .grid{{stroke:#e6e6e6}} .ref{{stroke:#999;stroke-dasharray:5 4}}
.tick{{font-size:12px;fill:#666}} .axis{{font-size:13px;fill:#444}} .legend,.label{{font-size:13px;fill:#222}}
.value{{font-size:13px;fill:#222}} .reflabel{{font-size:12px;fill:#777}}
</style></head><body>
<h1>Résultats de la campagne de répartition de charge</h1>
<p class="sub">Montée de {meta['start_rate']} à {meta['max']} req/s en {esc(meta['duration'])} ·
3 instances (backend3 deux fois moins puissant) · généré le {datetime.now():%d/%m/%Y à %H:%M}</p>
{''.join(parts)}
</body></html>"""
    out = RES / "resultats.html"
    out.write_text(page, encoding="utf-8")
    print(f"-> {out}  (ouvrir dans le navigateur)")


if __name__ == "__main__":
    main()
