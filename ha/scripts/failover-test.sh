#!/usr/bin/env bash
# Panne du répartiteur actif (lb1) et mesure de la bascule vue par un client.
# usage : ha/scripts/failover-test.sh <graceful|crash|hang> [durée_panne_s] [durée_sonde_s]
#   graceful : docker stop sur keepalived1 (annonce de priorité 0)
#   crash    : docker kill sur le Nginx de lb1
#   hang     : docker pause sur le Nginx de lb1
# Résultats dans ha/captures/ et summary.csv. Sous Windows : Git Bash ou WSL.
set -euo pipefail
export MSYS_NO_PATHCONV=1   # Git Bash : ne pas convertir /captures/... en chemin Windows

cd "$(dirname "$0")/../.."
SCENARIO=${1:-}
HOLD=${2:-15}     # durée de la panne
TOTAL=${3:-45}    # durée de la sonde
WARMUP=${WARMUP:-8}
VIP=${VIP:-172.30.0.100}

# service visé, commandes de panne et de retour, événement Docker de la panne
case "$SCENARIO" in
  graceful) TARGET=keepalived1; DOWN="stop";  UP="start";   EV_DOWN="kill" ;;   # docker stop émet « kill » (SIGTERM)
  crash)    TARGET=nginx;       DOWN="kill";  UP="start";   EV_DOWN="kill" ;;
  hang)     TARGET=nginx;       DOWN="pause"; UP="unpause"; EV_DOWN="pause" ;;
  *) sed -n '2,7p' "$0"; exit 1 ;;
esac
(( HOLD >= 6 && TOTAL >= WARMUP + HOLD + 10 )) || { echo "durées trop courtes"; exit 1; }

dc() { docker compose -f docker-compose.yml -f docker-compose.ha.yml "$@"; }
now() { dc exec -T client date +%s.%3N | tr -d '\r'; }

holder() {
  local s out=""
  for s in keepalived1 keepalived2; do
    dc exec -T "$s" ip -4 -o addr show dev eth0 2>/dev/null | grep -q " ${VIP}/" && out+="${s/keepalived/lb} "
  done
  echo "${out:-aucun}"
}

# Instant (epoch, ms) d'un événement Docker. L'heure relevée avant la commande serait trop tôt :
# « docker compose » met environ 0,5 s à agir sous Windows.
event_time() {  # service action depuis
  local id until
  id=$(dc ps -aq "$1" | tr -d '\r')
  until=$(now)
  docker events --since "$(( ${3%.*} - 1 ))" --until "$(( ${until%.*} + 1 ))" --filter "container=$id" \
      --format '{{.TimeNano}} {{.Action}}' 2>/dev/null | tr -d '\r' \
    | awk -v a="$2" '$2 == a && !done { printf "%.3f\n", $1 / 1e9; done = 1 }' || true
}

# shellcheck disable=SC2016  # variables évaluées dans le conteneur
cfg=$(dc exec -T keepalived1 sh -c 'echo "v${VRRP_VERSION}-adv${VRRP_ADVERT_INT}-w${CHECK_WEIGHT}"' | tr -d '\r')
TAG="${SCENARIO}-${cfg}-$(date +%Y%m%d-%H%M%S)"
echo "== $TAG"
[[ $(holder) == "lb1 " ]] || { echo "lb1 doit être seul à porter la VIP au départ"; exit 1; }

dc exec -d client tcpdump -i eth0 -n -U -w "/captures/${TAG}.pcap" 'vrrp or arp or tcp port 80'
dc exec -d client probe.sh "http://${VIP}/health" 0.1 "$TOTAL" "/captures/${TAG}.csv"
sleep "$WARMUP"

T_DOWN=$(now)
dc "$DOWN" "$TARGET"
sleep 5
echo "VIP portée par : $(holder)"
sleep $(( HOLD - 5 ))

T_UP=$(now)
dc "$UP" "$TARGET"
# après un crash, le sidecar doit rejoindre le nouvel espace réseau de Nginx
[[ $SCENARIO == crash ]] && dc up -d --force-recreate --no-deps keepalived1

while dc exec -T client pgrep -f probe.sh >/dev/null 2>&1; do sleep 1; done
dc exec -T client pkill tcpdump || true
echo "VIP portée par : $(holder)"

FAULT_T=$(event_time "$TARGET" "$EV_DOWN" "$T_DOWN"); FAULT_T=${FAULT_T:-$T_DOWN}
RECOVER_T=$(event_time "$TARGET" "$UP" "$T_UP");      RECOVER_T=${RECOVER_T:-$T_UP}

dc logs -t --tail 80 keepalived1 keepalived2 > "ha/captures/${TAG}-keepalived.log" 2>&1 || true
dc exec -T client analyze.sh "/captures/${TAG}.csv" "$FAULT_T" "$RECOVER_T" "$SCENARIO" | tee "ha/captures/${TAG}.txt"
