#!/usr/bin/env bash
# Repartition des requetes par instance, lue dans les logs nginx.
# Usage : scripts/distribution.sh [depuis]   ex. depuis = 2026-12-04T15:00:00Z ou 10s
set -euo pipefail
cd "$(dirname "$0")/.."

# IP -> nom du service (backend1, backend2, backend3)
declare -A NAME
for s in backend1 backend2 backend3; do
  cid=$(docker compose ps -q "$s")
  ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$cid")
  NAME[$ip]=$s
done

args=(logs --no-log-prefix)
[ $# -ge 1 ] && args+=(--since "$1")

docker compose "${args[@]}" nginx 2>/dev/null \
  | grep -o 'upstream=[0-9][0-9.]*' | cut -d= -f2 \
  | sort | uniq -c \
  | while read -r n ip; do echo "${NAME[$ip]:-$ip} $n"; done \
  | sort \
  | awk '{ c[$1]=$2; t+=$2 } END { for (k in c) printf "%-9s %6d  %5.1f %%\n", k, c[k], 100*c[k]/t }' \
  | sort
