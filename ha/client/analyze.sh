#!/usr/bin/env bash
# Analyse le CSV de probe.sh : disponibilité, coupures, bascules entre répartiteurs.
# usage : analyze.sh FICHIER_CSV [T_PANNE] [T_RETOUR] [SCENARIO]   (instants en epoch, ms)
# Ajoute une ligne par essai à summary.csv, à côté du CSV.
set -euo pipefail

CSV=${1:?usage: analyze.sh FICHIER_CSV [T_PANNE] [T_RETOUR] [SCENARIO]}
FAULT=${2:-0}
RECOVER=${3:-0}
SCENARIO=${4:-?}
SUMMARY=${SUMMARY:-$(dirname "$CSV")/summary.csv}

awk -F';' -v fault="$FAULT" -v recover="$RECOVER" -v scenario="$SCENARIO" \
    -v summary="$SUMMARY" -v csv="$(basename "$CSV")" '
function rel(t) { return t - t0 }
NR == 1 { next }
NR == 2 { t0 = $1 + 0 }
{
  t = $1 + 0; code = $2; lb = $3; n++; last_t = t
  if (code == "200") {
    ok++
    if (in_out) {
      d = t - last_ok
      outs++
      printf "  coupure %d : %.3f s (dernier OK t=%.3f s, retour t=%.3f s, %d %s)\n", \
             outs, d, rel(last_ok), rel(t), run, (run > 1 ? "requêtes en échec" : "requête en échec")
      if (d > max_out) max_out = d
      in_out = 0; run = 0
    }
    if (prev_lb != "" && lb != prev_lb) {
      printf "  bascule %s -> %s à t=%.3f s\n", prev_lb, lb, rel(t)
      if (fault > 0 && t >= fault && sw_fault == "" && (recover == 0 || t < recover)) sw_fault = t - fault
      if (recover > 0 && t >= recover && sw_back == "") sw_back = t - recover
    }
    prev_lb = lb; last_ok = t
    served[lb]++
  } else {
    fail++; run++
    if (!in_out) { in_out = 1; if (last_ok == "") last_ok = t0 }
  }
}
END {
  if (in_out) {
    d = last_t - last_ok; outs++
    printf "  coupure %d : >= %.3f s, toujours en cours à la fin de la sonde\n", outs, d
    if (d > max_out) max_out = d
  }
  avail = (n > 0) ? 100 * ok / n : 0
  printf "\nScénario            : %s\n", scenario
  printf "Requêtes            : %d (OK %d, échecs %d)\n", n, ok, fail
  printf "Disponibilité       : %.2f %%\n", avail
  printf "Plus longue coupure : %.3f s\n", max_out
  if (fault > 0)
    printf "Bascule             : %s\n", (sw_fault == "" ? "aucune" : sprintf("%.3f s entre la panne et la 1re réponse de l\047autre répartiteur", sw_fault))
  if (recover > 0)
    printf "Reprise             : %s\n", (sw_back == "" ? "aucune bascule de reprise observée" : sprintf("%.3f s entre le retour de lb1 et sa 1re réponse", sw_back))
  printf "Réponses            :"
  for (k in served) printf " %s=%d", (k == "" ? "?" : k), served[k]
  printf "\n"

  if (summary != "") {
    new_file = ((getline line < summary) <= 0)
    close(summary)
    if (new_file)
      print "fichier;scenario;requetes;echecs;disponibilite_pct;coupure_max_s;bascule_s;reprise_s" >> summary
    printf "%s;%s;%d;%d;%.2f;%.3f;%s;%s\n", csv, scenario, n, fail, avail, max_out, \
           (sw_fault == "" ? "" : sprintf("%.3f", sw_fault)), (sw_back == "" ? "" : sprintf("%.3f", sw_back)) >> summary
  }
}' "$CSV"
