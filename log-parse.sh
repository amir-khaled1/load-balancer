#!/bin/bash

# 1) clean the mojibake bytes, then count upstream hits
tr -cd '\11\12\15\40-\176' < nginx_logs.log > nginx_logs_clean.log
grep -oE 'upstream=[^ ]+' nginx_logs_clean.log | sort | uniq -c

# 2) pretty-print lb_telemetry lines
docker compose logs --no-log-prefix nginx | awk '
match($0, /lb_telemetry: registered backend\[([0-9]+)\] peer=([^, ]+)/, m) {
  printf "[REGISTER] backend[%s] peer=%s\n", m[1], m[2]
}
match($0, /lb_telemetry: cold_start_hold backend\[([0-9]+)\] \(([^)]+)\) reason=([^ ]+) healthy=([^ ]+) cov=([^ ]+) fit_rc=([^ ]+) params_ok=([^ ]+) fa=([^ ]+) fb=([^ ]+)/, m) {
  printf "[HOLD]     backend[%s] (%s) reason=%s healthy=%s cov=%s fit_rc=%s params=%s fa=%s fb=%s\n",
         m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9]
}
match($0, /lb_telemetry: backend\[([0-9]+)\] \(([^)]+)\) cold_start_done=([0-9]+) healthy=([0-9]+) cov=([^ ]+) alpha_ms=([^ ]+) beta=([^ ]+) in_flight=([0-9]+)/, m) {
  printf "[MODEL]    backend[%s] (%s) done=%s healthy=%s cov=%s alpha=%sms beta=%s inflight=%s\n",
         m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8]
}
match($0, /lb_telemetry: route uri=([^ ]+) n=([^ ]+) -> backend\[([0-9]+)\] \(([^)]+)\) eff_cost_ms=([^ ]+) in_flight=([0-9]+)/, m) {
  printf "[ROUTE]    %s (n=%s) -> backend[%s] (%s) cost=%sms inflight=%s\n",
         m[1], m[2], m[3], m[4], m[5], m[6]
}
match($0, /lb_telemetry: rejected uri=([^ ]+) n=([^ ]+) best_cost_ms=([^ ]+) threshold_ms=([^ ]+) status=([0-9]+) total_rejected=([0-9]+)/, m) {
  printf "[REJECT]   %s (n=%s) status=%s cost=%sms > thresh=%sms (total=%s)\n",
         m[1], m[2], m[5], m[3], m[4], m[6]
}
'