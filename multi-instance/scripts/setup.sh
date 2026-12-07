#!/usr/bin/env bash
# Prepare tout l'environnement en une commande. A lancer une fois apres git pull.
#   bash scripts/setup.sh
# Repart TOUJOURS d'une base neuve (le seed est recharge).
set -euo pipefail
cd "$(dirname "$0")/.."

ok() { printf '  \033[32mOK\033[0m  %s\n' "$1"; }
ko() { printf '  \033[31mERREUR\033[0m  %s\n' "$1"; exit 1; }

echo "1/4  Verification des outils"
for c in docker k6 python3 curl; do
  command -v "$c" >/dev/null || ko "$c n'est pas installe (voir GUIDE-VIDEO.md, section 0)"
done
docker compose version >/dev/null 2>&1 || ko "docker compose n'est pas disponible"
docker info >/dev/null 2>&1 || ko "Docker ne tourne pas (lancer Docker Desktop, ou : sudo service docker start)"
[ -f ../db/init/01-schema.sql ] && [ -f ../db/init/02-seed.sql ] || ko "db/init/ est incomplet : faire git pull sur la bonne branche"
ok "docker, k6, python3, curl, db/init"

echo "2/4  Suppression de l'ancienne stack et de l'ancienne base"
docker compose down -v --remove-orphans >/dev/null 2>&1 || true
ok "propre"

echo "3/4  Construction et demarrage (la 1re fois peut prendre quelques minutes)"
LB_ALGO=round_robin docker compose up -d --build
printf '  Chargement du jeu de donnees'
for i in $(seq 90); do
  if curl -sf "localhost:8080/feed?limit=1" 2>/dev/null | grep -q '"items"'; then break; fi
  [ "$i" -eq 90 ] && { echo; ko "l'API ne repond pas apres 3 min. Voir : docker compose logs db backend1"; }
  printf '.'; sleep 2
done
echo; ok "API prete"

echo "4/4  Verifications"
curl -sf localhost:8080/health >/dev/null || ko "GET /health"
ok "GET /health"
code=$(curl -s -o /dev/null -w '%{http_code}' "localhost:8080/posts/1")
[ "$code" = 200 ] || ko "GET /posts/1 renvoie $code (attendu 200)"
ok "GET /posts/1"
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST localhost:8080/posts \
  -H 'X-User-Id: 1' -H 'Content-Type: application/json' -d '{"content":"setup"}')
[ "$code" = 201 ] || ko "POST /posts renvoie $code (attendu 201)"
ok "POST /posts"
n=$(for _ in $(seq 9); do curl -s -o /dev/null -D - localhost:8080/health | grep -i '^x-upstream'; done | sort -u | wc -l)
[ "$n" -eq 3 ] || ko "seulement $n backend(s) sur 3 repondent"
ok "les 3 backends repondent"

echo
echo "Tout est pret."
echo "Suite (voir GUIDE-VIDEO.md) :"
echo "  terminal 2 : bash scripts/live-dist.sh"
echo "  terminal 1 : bash scripts/demo.sh round_robin"
