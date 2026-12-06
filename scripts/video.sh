#!/usr/bin/env bash
# Demo complete pour la video : UNE commande, rien a taper ni a cliquer ensuite.
#   bash scripts/video.sh
# Enchaine : preparation (setup.sh), les 6 algos un par un, l'affinite de hybrid,
# puis le tableau et les courbes finales. La page live (results/live.html) s'ouvre
# dans le navigateur et se met a jour toute seule toutes les 2 s.
#
# Options : ALGOS="round_robin least_conn" bash scripts/video.sh   (seulement certains algos)
#           PAUSE=8 (secondes entre deux algos), MAX=1500, DURATION=90s
set -euo pipefail
cd "$(dirname "$0")/.."

ALGOS=${ALGOS:-"round_robin least_conn ip_hash random_least_conn least_conn_weighted hybrid"}
PAUSE=${PAUSE:-8}

banner() {
  echo
  echo "################################################################"
  for line in "$@"; do printf '#  %s\n' "$line"; done
  echo "################################################################"
  echo
}
phase() { echo "$1" > results/phase.txt; }
open_page() {
  if command -v explorer.exe >/dev/null 2>&1 && command -v wslpath >/dev/null 2>&1; then
    explorer.exe "$(wslpath -w "$1")" >/dev/null 2>&1 || true      # WSL -> navigateur Windows
  elif command -v xdg-open >/dev/null 2>&1; then
    xdg-open "$1" >/dev/null 2>&1 || true
  else
    echo "Ouvrir dans le navigateur : $(pwd)/$1"
  fi
}

# Les anciens resultats sont mis de cote (rien n'est efface)
if [ -d results ] && [ -n "$(ls -A results 2>/dev/null)" ]; then
  mv results "results-avant-$(date +%Y%m%d-%H%M%S)"
fi
mkdir -p results

# Page live en arriere-plan
phase "Préparation de l'environnement"
python3 scripts/live_page.py 2>/dev/null &
LIVE=$!
trap 'kill $LIVE 2>/dev/null || true' EXIT
sleep 2
open_page results/live.html

banner "ETAPE 1 : PREPARATION DE L'ENVIRONNEMENT" \
       "Base neuve, demarrage des conteneurs, verifications automatiques"
sleep 3
bash scripts/setup.sh

banner "RESSOURCES DES CONTENEURS (limites CPU appliquees par Docker)"
for s in db nginx backend1 backend2 backend3; do
  nano=$(docker inspect -f '{{.HostConfig.NanoCpus}}' "$(docker compose ps -q "$s")" 2>/dev/null || echo 0)
  awk -v n="$s" -v c="$nano" 'BEGIN { printf "  %-9s %s CPU\n", n, (c > 0 ? c / 1e9 : "?") }'
done
echo
echo "  backend3 a deux fois moins de CPU que backend1 et backend2."
sleep 6

n=0
total=$(echo "$ALGOS" | wc -w)
for algo in $ALGOS; do
  n=$((n + 1))
  desc=$(head -1 "nginx/algos/$algo.conf" | sed 's/^# *//')
  phase "Algorithme $n / $total : $algo"
  banner "ALGORITHME $n / $total : $algo" "$desc" \
         "Montee en charge : de 50 a ${MAX:-1500} req/s en ${DURATION:-90s}"
  sleep 4
  bash scripts/demo.sh "$algo"
  if [ "$algo" = hybrid ]; then
    banner "hybrid : affinite des ecritures par utilisateur"
    sleep 2
    bash scripts/demo-affinity.sh
  fi
  sleep "$PAUSE"
done

phase "Résultats finaux"
banner "RESULTATS : TABLEAU COMPARATIF ET COURBES"
sleep 2
python3 scripts/compare.py
echo
python3 scripts/plot.py
sleep 2
open_page results/resultats.html

phase "Terminé · courbes finales dans results/resultats.html"
sleep 4   # laisse la page live afficher l'etat final
banner "FIN DE LA DEMONSTRATION"
