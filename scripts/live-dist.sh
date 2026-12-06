#!/usr/bin/env bash
# Affichage EN DIRECT de la repartition (pour la video).
# A lancer dans un 2e terminal pendant que k6 tourne : bash scripts/live-dist.sh   (Ctrl+C pour quitter)
cd "$(dirname "$0")/.." || exit 1
WINDOW=${WINDOW:-10s}

while true; do
  out=$(bash scripts/distribution.sh "$WINDOW" 2>/dev/null)
  algo=$(docker compose exec -T nginx sh -c 'head -1 /etc/nginx/conf.d/default.conf' 2>/dev/null | sed 's/^# *//')
  clear
  echo "Algo : ${algo:-?}"
  echo "Requetes recues par chaque instance (dernieres $WINDOW)"
  echo
  if [ -z "$out" ]; then
    echo "  (pas de trafic)"
  else
    echo "$out" | while read -r name n pct _; do
      bar=$(printf '%*s' "$(awk -v p="$pct" 'BEGIN{printf "%d", p/2}')" '' | tr ' ' '#')
      printf "  %-9s %5d  %5s %%  %s\n" "$name" "$n" "$pct" "$bar"
    done
  fi
  sleep 2
done
