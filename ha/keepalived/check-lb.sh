#!/bin/sh
# Santé du répartiteur, lancé par Keepalived chaque seconde. 0 = Nginx répond.
# /nginx_status est servi par Nginx lui-même : une panne de backend ne fait pas basculer la VIP.
exec curl --silent --fail --output /dev/null --max-time 0.8 "${1:-http://127.0.0.1/nginx_status}"
