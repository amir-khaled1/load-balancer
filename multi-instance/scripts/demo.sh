#!/usr/bin/env bash
# Lance UN algo : bascule nginx, lance k6 (montee en charge), affiche la repartition.
#   bash scripts/demo.sh <algo> [req/s max] [duree]
#   ex. bash scripts/demo.sh least_conn
#       bash scripts/demo.sh least_conn 2000 120s
# Le trafic monte de 50 req/s jusqu'au max pendant la duree.
set -euo pipefail
cd "$(dirname "$0")/.."

ALGO=${1:-}
export MAX=${2:-${MAX:-1500}}
export DURATION=${3:-${DURATION:-90s}}
ALGOS=$(ls nginx/algos | sed 's/\.conf$//' | tr '\n' ' ')

if [ -z "$ALGO" ] || [ ! -f "nginx/algos/$ALGO.conf" ]; then
  echo "Usage : bash scripts/demo.sh <algo> [req/s max] [duree]"
  echo "Algos : $ALGOS"
  exit 1
fi

if ! curl -sf localhost:8080/health >/dev/null 2>&1; then
  echo "La stack ne repond pas. Lancer d'abord : bash scripts/setup.sh"
  exit 1
fi

mkdir -p results
echo
echo "=====  $ALGO  |  montee de 50 a $MAX req/s en $DURATION  ====="
echo ">> nginx passe en $ALGO"
LB_ALGO=$ALGO docker compose up -d --force-recreate nginx >/dev/null 2>&1
for _ in $(seq 30); do curl -sf localhost:8080/health >/dev/null 2>&1 && break; sleep 1; done
sleep 2

# IP -> nom des backends et parametres de la rampe (pour la page live et scripts/plot.py)
for s in backend1 backend2 backend3; do
  echo "$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$(docker compose ps -q "$s")") $s"
done > "results/$ALGO-backends.txt" 2>/dev/null || true
printf '{"start_rate": %s, "max": %s, "duration": "%s"}\n' "${START:-50}" "$MAX" "$DURATION" > "results/$ALGO-meta.json"

start=$(date -u +%Y-%m-%dT%H:%M:%SZ)
printf '{"algo": "%s", "status": "running", "start": %s, "start_rate": %s, "max": %s, "duration": "%s"}\n' \
  "$ALGO" "$(date +%s)" "${START:-50}" "$MAX" "$DURATION" > results/current.json

# Par defaut, le tableau de bord k6 n'ouvre pas de serveur web : k6 se termine tout seul
# (la page live scripts/live_page.py sert a regarder en direct). Rapport HTML exporte quand meme.
# K6_LIVE=1 : tableau de bord k6 sur http://localhost:5665 (il faut alors fermer l'onglet a la fin).
if [ "${K6_LIVE:-0}" = 1 ]; then
  echo ">> Tableau de bord k6 : http://localhost:5665  (fermer l'onglet a la fin du test)"
  port=5665
else
  port=-1
fi
echo ">> Test en cours (montee en charge)..."
K6_WEB_DASHBOARD=true \
K6_WEB_DASHBOARD_PORT=$port \
K6_WEB_DASHBOARD_PERIOD=2s \
K6_WEB_DASHBOARD_EXPORT="results/$ALGO.html" \
  k6 run --summary-export "results/$ALGO.json" ../k6/test.js || true

sleep 2   # laisse nginx ecrire ses derniers logs
docker compose logs --no-log-prefix --since "$start" nginx > "results/$ALGO-nginx.log" 2>/dev/null || true
sed -i 's/"status": "running"/"status": "done"/' results/current.json

echo
echo ">> Repartition des requetes ($ALGO)"
bash scripts/distribution.sh "$start" | tee "results/$ALGO-distribution.txt"
echo
echo "Rapport k6 : results/$ALGO.html   |   Courbes de tous les algos : python3 scripts/plot.py"
