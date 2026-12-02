#!/usr/bin/env bash
set -euo pipefail

LOG_FILE="${1:-logs.txt}"

if [[ ! -f "$LOG_FILE" ]]; then
  echo "Error: Log file '$LOG_FILE' not found." >&2
  exit 1
fi

awk '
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

match($0, /\[ROUTE\][[:space:]]+([A-Z]+[[:space:]]+[^[:space:]]+)[[:space:]]+\(n=[^)]+\)[[:space:]]+->[[:space:]]+backend\[[0-9]+\][[:space:]]+\(([^)]+)\)/, m) {
  ep = norm_ep(m[1])
  b = m[2]
  gsub(/^[[:space:]]+|[[:space:]]+$/, "", b)
  routed[ep, b]++
  route_total++
  eps[ep] = 1
  backends[b] = 1
  next
}

match($0, /\[REJECT\][[:space:]]+([A-Z]+[[:space:]]+[^[:space:]]+)[[:space:]]+\(n=[^)]+\)[[:space:]]+status=[0-9]+/, m) {
  ep = norm_ep(m[1])
  refused[ep]++
  reject_total++
  eps[ep] = 1
  next
}

END {
  printf "File: %s\n", "'"$LOG_FILE"'"
  printf "Matched [ROUTE]: %d | Matched [REJECT]: %d\n\n", route_total + 0, reject_total + 0

  printf "%-22s %8s %8s", "ENDPOINT", "TOTAL", "REFUSED"
  for (b in backends) {
    printf " %18s", b
  }
  printf "\n"

  for (ep in eps) {
    ref_c = refused[ep] + 0
    r_sum = 0
    for (b in backends) {
      r_sum += routed[ep, b] + 0
    }
    tot_c = r_sum + ref_c
    grand_tot += tot_c
    grand_ref += ref_c

    printf "%-22s %8d %8d", ep, tot_c, ref_c
    for (b in backends) {
      c = routed[ep, b] + 0
      grand_b[b] += c
      printf " %18d", c
    }
    printf "\n"
  }

  printf "\n%-22s %8d %8d", "TOTAL", grand_tot + 0, grand_ref + 0
  for (b in backends) {
    printf " %18d", grand_b[b] + 0
  }
  printf "\n"
}
' "$LOG_FILE"