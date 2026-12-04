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

start=$(date -u +%Y-%m-%dT%H:%M:%SZ)
echo ">> Test en cours. Tableau de bord en direct : http://localhost:5665"
echo ">> A LA FIN DU TEST : fermer l'onglet du tableau de bord pour voir la repartition"
echo "   (k6 attend que l'onglet soit ferme avant de se terminer)"
K6_WEB_DASHBOARD=true \
K6_WEB_DASHBOARD_PERIOD=2s \
K6_WEB_DASHBOARD_EXPORT="results/$ALGO.html" \
  k6 run --summary-export "results/$ALGO.json" k6/test.js

sleep 2   # laisse nginx ecrire ses derniers logs
echo
echo ">> Repartition des requetes ($ALGO)"
bash scripts/distribution.sh "$start" | tee "results/$ALGO-distribution.txt"
echo
echo "Rapport graphique : results/$ALGO.html"
