#!/usr/bin/env bash
# traffic.sh — traffic generator for the U3 observability challenge.
# Runs on despliegue, against your own Reservas and Informes sites.
#
#   STUDENT_ID=<id> ./traffic.sh normal [minutes]   steady background traffic (Ctrl-C to stop)
#   STUDENT_ID=<id> ./traffic.sh bruteforce         ~2 min of failed Basic logins on Informes
#   STUDENT_ID=<id> ./traffic.sh scan               ~1 min of a vulnerability scanner (404s)
#   STUDENT_ID=<id> ./traffic.sh outage             the Reservas app stops for ~3 min (503s)
#   STUDENT_ID=<id> ./traffic.sh slow               ~2 min of load on Reservas (latency)
#   STUDENT_ID=<id> ./traffic.sh gameday            ~25 min: normal traffic + 3 random incidents
#
# Optional environment:
#   INFORMES_USER / INFORMES_PASS   a valid Informes user. Leave both unset in the
#                                   guided session: Informes is still Apache Basic
#                                   auth there, and lectora is not that user.
#                                   After lab U3.2, use lectora.
#   OUTAGE_TARGET=reservas|tomcat   what "outage" stops (default reservas: docker compose
#                                   stop app; tomcat: sudo systemctl stop tomcat)
#   RESERVAS_DIR                    the Reservas Compose project (default ~/reservas)
#   CA                              lab CA (default /etc/apache2/certs/lab-ca.crt)
#
# The bruteforce scenario only tries users that do not exist in the Informes realm,
# so LockOutRealm never locks lectora, deployer or tcadmin.
# "outage" uses `docker compose stop` / `start`, never `down`: down would delete the
# Keycloak container and the daw realm with it.

set -u

ID=${STUDENT_ID:?set STUDENT_ID, e.g. STUDENT_ID=ab12cd ./traffic.sh normal}
CA=${CA:-/etc/apache2/certs/lab-ca.crt}
R=https://reservas.$ID.despliegue.internal
I=https://informes.$ID.despliegue.internal
RESERVAS_DIR=${RESERVAS_DIR:-$HOME/reservas}
OUTAGE_TARGET=${OUTAGE_TARGET:-reservas}
UA_BROWSER="Mozilla/5.0 (X11; Linux x86_64) traffic-sh/1.0"
UA_SCANNER="Mozilla/5.0 zgrab/0.x"
NETRC=""
PIDS=()

if [ -n "${INFORMES_USER:-}" ] && [ -n "${INFORMES_PASS:-}" ]; then
  NETRC=$(mktemp)
  chmod 600 "$NETRC"
  printf 'machine informes.%s.despliegue.internal login %s password %s\n' \
    "$ID" "$INFORMES_USER" "$INFORMES_PASS" > "$NETRC"
else
  echo "INFORMES_USER/INFORMES_PASS not set: normal traffic will not log in to Informes." >&2
fi

req() { curl -s -o /dev/null --max-time 10 --cacert "$CA" "$@"; }
now() { date -u +%H:%M:%S; }
rnd() { echo $(( $1 + RANDOM % ($2 - $1 + 1) )); }

cleanup() {
  for p in "${PIDS[@]:-}"; do [ -n "$p" ] && kill "$p" 2>/dev/null; done
  service_up quiet
  [ -n "$NETRC" ] && rm -f "$NETRC"
}
trap 'cleanup; exit 130' INT TERM
trap cleanup EXIT

service_down() {
  if [ "$OUTAGE_TARGET" = tomcat ]; then
    sudo systemctl stop tomcat
  else
    (cd "$RESERVAS_DIR" && docker compose stop app >/dev/null 2>&1)
  fi
}

service_up() {
  if [ "$OUTAGE_TARGET" = tomcat ]; then
    if [ "${1:-}" = quiet ]; then sudo -n systemctl start tomcat 2>/dev/null; else sudo systemctl start tomcat; fi
  else
    (cd "$RESERVAS_DIR" && docker compose start app >/dev/null 2>&1)
  fi
}

# One request of ordinary use, chosen at random.
one_normal() {
  local n=$(( RANDOM % 100 ))
  if   [ $n -lt 40 ]; then req -A "$UA_BROWSER" "$R/"
  elif [ $n -lt 52 ]; then req -A "kube-probe/1.0" "$R/health"
  elif [ $n -lt 54 ]; then req -A "$UA_BROWSER" "$R/attachments/floorplan-$ID.txt"
  elif [ $n -lt 62 ]; then req -A "python-requests/2.31" -X POST -H 'Content-Type: application/json' \
                             -d '{"guest_name":"Ana","slot_at":"2026-12-18T10:00"}' "$R/bookings"
  elif [ $n -lt 66 ]; then req -A "$UA_BROWSER" "$R/favicon.ico"
  elif [ $n -lt 88 ]; then
    if [ -n "$NETRC" ]; then req -A "$UA_BROWSER" --netrc-file "$NETRC" "$I/report"
    else req -A "$UA_BROWSER" "$R/"; fi
  elif [ $n -lt 90 ]; then req -A "$UA_BROWSER" "$I/"      # a browser's first try, before it sends the password
  else req -A "$UA_BROWSER" "http://reservas.$ID.despliegue.internal/"
  fi
}

normal() {          # $1 = seconds (0 = until stopped)
  local end=$(( $(date +%s) + ${1:-0} ))
  while [ "${1:-0}" -eq 0 ] || [ "$(date +%s)" -lt $end ]; do
    one_normal
    sleep "0.$(rnd 2 6)"
  done
}

bruteforce() {
  local users=(admin root intruso test informes-admin) n=$(rnd 90 140) i
  for ((i = 0; i < n; i++)); do
    req -A "python-requests/2.31" -u "${users[RANDOM % ${#users[@]}]}:pass$RANDOM" "$I/"
    sleep "0.$(rnd 5 9)"
  done
}

scan() {
  local paths=(/.env /.git/config /wp-login.php /wp-admin/ /phpmyadmin/ /admin/ /backup.zip
               /config.php /server-status /manager/html /actuator/health /.aws/credentials
               /cgi-bin/test.cgi /api/v1/users /xmlrpc.php /db.sql /old/ /test.php) i
  for ((i = 0; i < 320; i++)); do
    if [ $(( RANDOM % 2 )) -eq 0 ]; then h=$R; else h=$I; fi
    req -A "$UA_SCANNER" "$h${paths[RANDOM % ${#paths[@]}]}"
    sleep 0.15
  done
}

outage() {          # $1 = seconds down
  service_down
  sleep "${1:-180}"
  service_up
}

slow() {            # $1 = seconds of load
  ab -q -t "${1:-120}" -n 1000000 -c 40 -H "User-Agent: ApacheBench/2.3" "$R/" >/dev/null 2>&1
}

run_incident() {    # $1 = name; prints its UTC start and end to stdout
  local start; start=$(now)
  case $1 in
    bruteforce) bruteforce ;;
    scan)       scan ;;
    outage)     outage 180 ;;
    slow)       slow 120 ;;
  esac
  echo "$1 $start $(now)"
}

gameday() {
  local key="gameday-$ID-$(date -u +%Y%m%dT%H%M).key" plan incidents=(bruteforce scan outage slow) lines=""
  plan=$(printf '%s\n' "${incidents[@]}" | shuf | head -n 3)
  echo "Game day started at $(now) UTC. It ends after three incidents, in about 25 minutes."
  echo "Watch your dashboard and your alerts. Write down what you see and when."
  echo "Do not open $key: hand it in with your incident log."
  normal 0 & PIDS+=($!)
  sleep "$(rnd 180 300)"
  for inc in $plan; do
    lines+="$(run_incident "$inc")"$'\n'
    sleep "$(rnd 180 300)"
  done
  printf '%s' "$lines" | gzip | base64 > "$key"
  echo "Game day finished at $(now) UTC. Key: $key"
}

case ${1:-} in
  normal)     echo "Normal traffic on $R and $I. Ctrl-C to stop."; normal $(( ${2:-0} * 60 )) ;;
  bruteforce) echo "Brute force on $I from $(now) UTC";  bruteforce; echo "done $(now)" ;;
  scan)       echo "Scan on both sites from $(now) UTC"; scan;       echo "done $(now)" ;;
  outage)     echo "Outage ($OUTAGE_TARGET) from $(now) UTC"; outage 180; echo "back $(now)" ;;
  slow)       echo "Load on $R from $(now) UTC";         slow 120;   echo "done $(now)" ;;
  gameday)    gameday ;;
  *) sed -n '2,10p' "$0"; exit 2 ;;
esac
