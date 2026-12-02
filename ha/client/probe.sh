#!/usr/bin/env bash
# Sonde de disponibilité : une requête HTTP (nouvelle connexion TCP) toutes les INTERVAL s.
# CSV séparé par « ; » : t (epoch, ms) ; code (000 = pas de réponse) ; X-LB ; X-Upstream ; durée (s)
# usage : probe.sh [URL] [INTERVAL_S] [DURATION_S] [FICHIER_CSV]
set -u

URL=${1:-http://172.30.0.100/health}
INTERVAL=${2:-0.1}
DURATION=${3:-60}
OUT=${4:-/captures/probe.csv}
TIMEOUT=${PROBE_TIMEOUT:-0.5}   # au-delà, la requête compte comme un échec

echo "t;code;lb;upstream;time_total" > "$OUT"
end=$(( $(date +%s) + DURATION ))
while (( $(date +%s) < end )); do
  t=$(date +%s.%3N)
  r=$(curl --silent --output /dev/null --max-time "$TIMEOUT" \
        --write-out '%{http_code};%header{x-lb};%header{x-upstream};%{time_total}' "$URL")
  echo "$t;$r" >> "$OUT"
  sleep "$INTERVAL"
done
