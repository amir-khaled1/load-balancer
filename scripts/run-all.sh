#!/usr/bin/env bash
# Lance les 6 algos l'un apres l'autre, puis affiche le tableau comparatif.
#   bash scripts/run-all.sh
#   RATE=200 DURATION=60s bash scripts/run-all.sh
#   ALGOS="round_robin least_conn" bash scripts/run-all.sh
set -euo pipefail
cd "$(dirname "$0")/.."

ALGOS=${ALGOS:-"round_robin least_conn ip_hash random_least_conn least_conn_weighted hybrid"}
PAUSE=${PAUSE:-15}

for algo in $ALGOS; do
  bash scripts/demo.sh "$algo" "${RATE:-200}" "${DURATION:-60s}"
  echo "Pause de ${PAUSE}s..."
  sleep "$PAUSE"
done

echo
python3 scripts/compare.py
