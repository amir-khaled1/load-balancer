# Keepalived (VRRP) en sidecar : il partage la pile réseau du conteneur Nginx qu'il protège
# (network_mode: service:<lb>). Valeurs par défaut des variables : render-config.sh
FROM alpine:3.22

RUN apk add --no-cache keepalived curl iproute2

COPY render-config.sh entrypoint.sh check-lb.sh /usr/local/bin/
# Fins de ligne Windows (CRLF) -> LF
RUN sed -i 's/\r$//' /usr/local/bin/*.sh && chmod 0755 /usr/local/bin/*.sh

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
