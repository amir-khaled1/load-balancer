#!/usr/bin/env bash
set -euo pipefail

SRC_RAW="${1:-nginx_logs.log}"
LB_INPUT="${2:-}"
OUT_REPORT="${3:-logs.txt}"
CLEAN_LOG="nginx_logs_clean.log"

# 1) Strip non-ASCII/control mojibake (keeping TAB, LF, CR, and printable ASCII), then count upstream hits
tr -cd '\11\12\15\40-\176' < "$SRC_RAW" > "$CLEAN_LOG"
echo "=== Upstream Hit Counts ($CLEAN_LOG) ==="
grep -oE 'upstream=[^ ]+' "$CLEAN_LOG" | sort | uniq -c | sort -rn

echo ""
echo "=== lb_telemetry Stream & Endpoint Report ==="

# 2) Read from provided file, $CLEAN_LOG (if it has lb_telemetry), or docker compose logs
if [[ -n "$LB_INPUT" ]]; then
  stream_cmd=(cat "$LB_INPUT")
elif grep -q 'lb_telemetry:' "$CLEAN_LOG" 2>/dev/null; then
  stream_cmd=(cat "$CLEAN_LOG")
else
  stream_cmd=(docker compose logs --no-log-prefix nginx)
fi

{
  "${stream_cmd[@]}" | awk '
  function extract_ts(line,    t) {
    if (match(line, /[0-9]{4}\/[0-9]{2}\/[0-9]{2} ([0-9]{2}:[0-9]{2}:[0-9]{2})/, t)) {
      return t[1]
    }
    return "--:--:--"
  }

  function extract_method(line,    rm) {
    if (match(line, /request: "([A-Z]+) /, rm)) {
      return rm[1] " "
    }
    return ""
  }

  function norm_ep(ep,    parts, method, path) {
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", ep)
    if (match(ep, /^([A-Z]+)[[:space:]]+([^[:space:]]+)/, parts)) {
      method = parts[1]
      path = parts[2]
      sub(/\?.*$/, "", path)
      gsub(/\/[0-9]+(\/|$)/, "/<id>\\1", path)
      return method " " path
    }
    return ep
  }

  {
    ts = extract_ts($0)
    method = extract_method($0)
  }

  match($0, /lb_telemetry: registered backend\[([0-9]+)\] peer=([^, ]+)/, m) {
    printf "%s [REGISTER] backend[%s] peer=%s\n", ts, m[1], m[2]
    next
  }

  match($0, /lb_telemetry: cold_start_hold backend\[([0-9]+)\] \(([^)]+)\) reason=([^ ]+) healthy=([^ ]+) cov=([^ ]+) fit_rc=([^ ]+) params_ok=([^ ]+) fa=([^ ]+) fb=([^ ]+)/, m) {
    printf "%s [HOLD]     backend[%s] (%s) reason=%s healthy=%s cov=%s fit_rc=%s params=%s fa=%s fb=%s\n",
           ts, m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9]
    next
  }

  match($0, /lb_telemetry: backend\[([0-9]+)\] \(([^)]+)\) cold_start_done=([0-9]+) healthy=([0-9]+) cov=([^ ]+) alpha_ms=([^ ,]+) beta=([^ ,]+) in_flight=([0-9]+)/, m) {
    printf "%s [MODEL]    backend[%s] (%s) done=%s healthy=%s cov=%s alpha=%sms beta=%s inflight=%s\n",
           ts, m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8]
    next
  }

  match($0, /lb_telemetry: route uri=([^ ]+) n=([^ ]+) -> backend\[([0-9]+)\] \(([^)]+)\) eff_cost_ms=([^ ,]+) in_flight=([0-9]+)/, m) {
    raw_ep = (method != "" ? method m[1] : m[1])
    ep = norm_ep(raw_ep)
    b = m[4]
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", b)

    routed[ep, b]++
    ep_seen[ep] = 1
    backends[b] = 1
    route_cnt++

    printf "%s [ROUTE]    %s%s (n=%s) -> backend[%s] (%s) cost=%sms inflight=%s\n",
           ts, method, m[1], m[2], m[3], m[4], m[5], m[6]
    next
  }

  match($0, /lb_telemetry: rejected uri=([^ ]+) n=([^ ]+) best_cost_ms=([^ ]+) threshold_ms=([^ ]+) status=([0-9]+) total_rejected=([0-9]+)/, m) {
    raw_ep = (method != "" ? method m[1] : m[1])
    ep = norm_ep(raw_ep)

    refused[ep]++
    ep_seen[ep] = 1
    reject_cnt++

    printf "%s [REJECT]   %s%s (n=%s) status=%s cost=%sms > thresh=%sms (total=%s)\n",
           ts, method, m[1], m[2], m[5], m[3], m[4], m[6]
    next
  }

  match($0, /lb_telemetry: threshold_(increase|decrease) ([0-9.]+)ms[[:space:]]*->[[:space:]]*([0-9.]+)ms( \(min_flight=([0-9]+) window_rejects=([0-9]+)\))?/, m) {
    dir = (m[1] == "increase") ? "UP  " : "DOWN"
    if (m[5] != "" && m[6] != "") {
      printf "%s [THRESHOLD] %s %sms -> %sms (min_flight=%s window_rejects=%s)\n",
             ts, dir, m[2], m[3], m[5], m[6]
    } else {
      printf "%s [THRESHOLD] %s %sms -> %sms\n", ts, dir, m[2], m[3]
    }
    threshold_cnt++
    next
  }

  /lb_telemetry:/ {
    printf "%s [OTHER]    %s\n", ts, $0
  }

  END {
    printf "\n==================================================================\n"
    printf " ENDPOINT ROUTED vs. REFUSED REPORT\n"
    printf "==================================================================\n"
    printf "Total [ROUTE]: %d | Total [REJECT]: %d | Total [THRESHOLD]: %d | Total Telemetry Decisions: %d\n\n",
           route_cnt + 0, reject_cnt + 0, threshold_cnt + 0, (route_cnt + reject_cnt)

    printf "%-22s %8s %8s %9s", "ENDPOINT", "TOTAL", "REFUSED", "REFUSED%"
    for (b in backends) {
      printf " %18s", b
    }
    printf "\n"
    printf "%-22s %8s %8s %9s", "----------------------", "--------", "--------", "---------"
    for (b in backends) {
      printf " %18s", "------------------"
    }
    printf "\n"

    for (ep in ep_seen) {
      ref_c = refused[ep] + 0
      r_sum = 0
      for (b in backends) {
        r_sum += routed[ep, b] + 0
      }
      tot_c = r_sum + ref_c
      ref_pct = (tot_c > 0) ? (ref_c * 100.0 / tot_c) : 0.0

      grand_tot += tot_c
      grand_ref += ref_c

      printf "%-22s %8d %8d %8.2f%%", ep, tot_c, ref_c, ref_pct
      for (b in backends) {
        c = routed[ep, b] + 0
        grand_b[b] += c
        printf " %18d", c
      }
      printf "\n"
    }

    printf "%-22s %8s %8s %9s\n",
           "----------------------", "--------", "--------", "---------"
    grand_pct = (grand_tot > 0) ? (grand_ref * 100.0 / grand_tot) : 0.0
    printf "%-22s %8d %8d %8.2f%%", "TOTAL", grand_tot + 0, grand_ref + 0, grand_pct
    for (b in backends) {
      printf " %18d", grand_b[b] + 0
    }
    printf "\n"
  }
  '
} | tee "$OUT_REPORT"