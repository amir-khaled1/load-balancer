#!/usr/bin/env bash
# Lance le meme test k6 sur chacun des 6 algos, l'un apres l'autre.
# Usage : RATE=40 DURATION=60s scripts/run-all.sh
#         ALGOS="round_robin least_conn" scripts/run-all.sh   (seulement certains algos)
set -euo pipefail
cd "$(dirname "$0")/.."

ALGOS=${ALGOS:-"round_robin least_conn ip_hash random_least_conn least_conn_weighted hybrid"}
export RATE=${RATE:-40}
export DURATION=${DURATION:-60s}
export USERS=${USERS:-20}
PAUSE=${PAUSE:-15}            # repos entre deux tests (secondes)

mkdir -p results
docker compose up -d          # db + backends + nginx

for algo in $ALGOS; do
  [ -f "nginx/algos/$algo.conf" ] || { echo "Algo inconnu : $algo"; exit 1; }
  echo
  echo "=================  $algo  (RATE=$RATE req/s, $DURATION)  ================="

  # nginx est recree avec la config de l'algo (logs remis a zero)
  LB_ALGO=$algo docker compose up -d --force-recreate nginx
  for _ in $(seq 30); do curl -sf localhost:8080/health >/dev/null && break; sleep 1; done
  sleep 3

  start=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  K6_WEB_DASHBOARD=true \
  K6_WEB_DASHBOARD_PERIOD=2s \
  K6_WEB_DASHBOARD_EXPORT="results/$algo.html" \
  k6 run --summary-export "results/$algo.json" k6/test.js

  sleep 2                     # laisse nginx vider son buffer de logs
  scripts/distribution.sh "$start" | tee "results/$algo-distribution.txt"

  echo "Pause de ${PAUSE}s..."
  sleep "$PAUSE"
done

echo
python3 scripts/compare.py
