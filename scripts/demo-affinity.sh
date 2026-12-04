#!/usr/bin/env bash
# Pour l'algo hybrid : montre que les ecritures d'un meme utilisateur
# vont toujours sur la meme instance, alors que les lectures tournent.
#   bash scripts/demo.sh hybrid   (ou juste : LB_ALGO=hybrid docker compose up -d nginx)
#   bash scripts/demo-affinity.sh
set -euo pipefail
cd "$(dirname "$0")/.."

declare -A NAME
for s in backend1 backend2 backend3; do
  ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$(docker compose ps -q "$s")")
  NAME[$ip]=$s
done
who() { local ip; ip=$(grep -i '^x-upstream' | head -1 | sed -E 's/^[^:]*: *([0-9.]+).*/\1/'); echo "${NAME[$ip]:-$ip}"; }

echo "Ecritures (POST /posts) : chaque utilisateur reste sur la meme instance"
for u in 1 2 3 4 5 6; do
  printf '  utilisateur %-2s -> ' "$u"
  for _ in 1 2 3 4 5; do
    curl -s -o /dev/null -D - -X POST localhost:8080/posts \
      -H "X-User-Id: $u" -H 'Content-Type: application/json' -d '{"content":"demo affinite"}' | who | tr '\n' ' '
  done
  echo
done

echo
echo "Lectures (GET /posts/1) : chacun son tour"
printf '  '
for _ in 1 2 3 4 5 6; do curl -s -o /dev/null -D - localhost:8080/posts/1 | who | tr '\n' ' '; done
echo
