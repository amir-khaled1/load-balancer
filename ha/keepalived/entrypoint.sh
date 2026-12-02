#!/bin/sh
# Lance Keepalived dans la pile réseau du conteneur Nginx et le surveille
set -eu

CONF=${KEEPALIVED_CONF:-/etc/keepalived/keepalived.conf}
IFACE=${VRRP_INTERFACE:-eth0}

mkdir -p "$(dirname "$CONF")"
/usr/local/bin/render-config.sh > "$CONF"
echo "$CONF :"
cat "$CONF"

# -n premier plan, -l journal sur la console, -D détaillé, -P VRRP seul (pas de LVS)
keepalived --dont-fork --log-console --log-detail --vrrp --use-file="$CONF" "$@" &
KA=$!

# docker stop : SIGTERM transmis à Keepalived, qui annonce une priorité 0 avant de quitter
stop() {
  kill -TERM "$KA" 2>/dev/null || true
  wait "$KA" || true
  exit 0
}
trap stop TERM INT

# Si Nginx s'arrête ou redémarre, son interface disparaît. On quitte en erreur pour que
# « restart » relance le sidecar dans le nouvel espace réseau de Nginx.
while kill -0 "$KA" 2>/dev/null; do
  if ! ip link show "$IFACE" >/dev/null 2>&1; then
    echo "entrypoint: interface $IFACE disparue, arrêt du sidecar" >&2
    kill -TERM "$KA" 2>/dev/null || true
    wait "$KA" || true
    exit 1
  fi
  sleep 1 &
  wait $! || true
done

wait "$KA"
