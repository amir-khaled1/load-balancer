#!/bin/sh
# Génère keepalived.conf (sortie standard) à partir des variables VRRP_* et CHECK_*
set -eu

: "${VRRP_VIP:?VRRP_VIP manquante (ex. 172.30.0.100/24)}"
NAME=${VRRP_NAME:-$(hostname)}
IFACE=${VRRP_INTERFACE:-eth0}
STATE=${VRRP_STATE:-BACKUP}
PRIORITY=${VRRP_PRIORITY:-100}
VRID=${VRRP_ROUTER_ID:-51}
ADVERT=${VRRP_ADVERT_INT:-1}
VERSION=${VRRP_VERSION:-2}
PREEMPT=${VRRP_PREEMPT:-true}
CHECK_URL=${CHECK_URL:-http://127.0.0.1/nginx_status}
CHECK_INTERVAL=${CHECK_INTERVAL:-1}
CHECK_TIMEOUT=${CHECK_TIMEOUT:-1}
CHECK_FALL=${CHECK_FALL:-2}
CHECK_RISE=${CHECK_RISE:-2}
CHECK_WEIGHT=${CHECK_WEIGHT:-0}

# VRRPv2 n'accepte que des secondes entières ; les centièmes (ex. 0.2) demandent VRRPv3
case "$VERSION:$ADVERT" in
  2:*.*) echo "render-config: advert_int $ADVERT demande VRRP_VERSION=3" >&2; exit 1 ;;
esac

# nopreempt n'est accepté qu'avec l'état initial BACKUP
preempt_line=""
if [ "$PREEMPT" = false ]; then
  STATE=BACKUP
  preempt_line="    nopreempt"
fi

# Multicast 224.0.0.18 par défaut, unicast vers le pair si VRRP_UNICAST_PEER est défini
unicast_block=""
if [ -n "${VRRP_UNICAST_PEER:-}" ]; then
  unicast_block="    unicast_peer {
        $VRRP_UNICAST_PEER
    }"
fi

cat <<EOF
# Généré par render-config.sh

global_defs {
    router_id ${NAME}
    vrrp_version ${VERSION}
    # ARP gratuits du nouveau MASTER : 3 envois, répétés 1 s plus tard
    vrrp_garp_master_delay 1
    vrrp_garp_master_repeat 3
    enable_script_security
    script_user root
}

# weight 0 : un échec du contrôle met l'instance en FAULT (annonce de priorité 0)
vrrp_script chk_lb {
    script "/usr/local/bin/check-lb.sh ${CHECK_URL}"
    interval ${CHECK_INTERVAL}
    timeout ${CHECK_TIMEOUT}
    fall ${CHECK_FALL}
    rise ${CHECK_RISE}
    weight ${CHECK_WEIGHT}
}

vrrp_instance VI_LB {
    state ${STATE}
    interface ${IFACE}
    virtual_router_id ${VRID}
    priority ${PRIORITY}
    advert_int ${ADVERT}
${preempt_line}
${unicast_block}
    virtual_ipaddress {
        ${VRRP_VIP} dev ${IFACE} label ${IFACE}:vip
    }
    track_script {
        chk_lb
    }
}
EOF
