#!/usr/bin/env bash
# check-u03.sh — is this `despliegue` guest ready for the Unit 3 labs?
#
# Checks that the state left by every Unit 1 and Unit 2 lab is in place:
# BIND, Apache (vhosts + HTTPS), Tomcat, the Reservas stack with LDAP and
# Keycloak (RS256), the HS256 issuer retired, the log stack, and the note.
#
# Run it on despliegue, as the normal user (no sudo):
#   bash ~/reservas/scripts/check-u03.sh
# Options: RESERVAS_DIR (default ~/reservas), LOGSTACK_DIR (default ~/logstack).
#
# It creates one booking named "check-u03" to prove a Keycloak token works.
# It prints the passwords of the lab users only (ana-lab), never your .env secrets.
# Exit code: 0 if everything passes, 1 otherwise.

set -u

RESERVAS_DIR="${RESERVAS_DIR:-$HOME/reservas}"
LOGSTACK_DIR="${LOGSTACK_DIR:-$HOME/logstack}"
IP="192.168.56.10"
CA="/etc/apache2/certs/lab-ca.crt"

PASS=0
FAIL=0
FAILED=()

if [ -t 1 ]; then G=$'\e[32m'; R=$'\e[31m'; B=$'\e[1m'; N=$'\e[0m'; else G=; R=; B=; N=; fi

ok()   { PASS=$((PASS + 1)); printf '  %sOK%s    %s\n' "$G" "$N" "$1"; }
bad()  { FAIL=$((FAIL + 1)); FAILED+=("$1 [$2]"); printf '  %sFAIL%s  %s\n        → %s (lab %s)\n' "$R" "$N" "$1" "$3" "$2"; }
section() { printf '\n%s%s%s\n' "$B" "$1" "$N"; }

# check "description" "lab" "hint" command...
check() {
  local desc="$1" lab="$2" hint="$3"; shift 3
  if "$@" >/dev/null 2>&1; then ok "$desc"; else bad "$desc" "$lab" "$hint"; fi
}

http_code() { curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$@" 2>/dev/null; }
env_get()   { grep -E "^$1=" "$RESERVAS_DIR/.env" 2>/dev/null | tail -n 1 | cut -d= -f2- | tr -d '"'"'"; }
json_get()  { python3 -c "import sys,json; print(json.load(sys.stdin).get('$1',''))" 2>/dev/null; }

# ---------------------------------------------------------------------------
section "Files in $RESERVAS_DIR"

if [ ! -d "$RESERVAS_DIR" ]; then
  bad "$RESERVAS_DIR exists" "U1.4" "clone DAWEB-2026 and move reservas to ~/reservas"
  printf '\n%sCannot continue without the project directory.%s\n' "$R" "$N"
  exit 1
fi
cd "$RESERVAS_DIR" || exit 1

check ".env exists"                        U1.4 "cp .env.example .env and fill it in" test -f .env
STUDENT_ID="$(env_get STUDENT_ID)"
check "STUDENT_ID is set in .env"          U1.4 "set STUDENT_ID=<your id> in .env" \
  bash -c "[ -n '$STUDENT_ID' ] && [ '$STUDENT_ID' != alumno01 ]"
ZONE="${STUDENT_ID}.despliegue.internal"

for key in LDAP_ADMIN_PASSWORD KEYCLOAK_ADMIN_PASSWORD JWKS_URL; do
  check ".env defines $key" U1.5 "add $key to .env (see .env.example)" bash -c "[ -n '$(env_get $key)' ]"
done
check ".env: JWT_ISSUER is the Keycloak realm" U1.5 "JWT_ISSUER=http://127.0.0.1:8180/realms/daw" \
  test "$(env_get JWT_ISSUER)" = "http://127.0.0.1:8180/realms/daw"
check ".env: JWT_AUDIENCE is bookings-api"     U1.5 "JWT_AUDIENCE=bookings-api" \
  test "$(env_get JWT_AUDIENCE)" = "bookings-api"

check "ldap/bootstrap.ldif exists"         U1.5 "create ldap/bootstrap.ldif" test -f ldap/bootstrap.ldif
check "app/app.py verifies RS256 with JWKS" U1.5 "replace the HS256 check in require_bearer" \
  bash -c 'grep -q RS256 app/app.py && grep -q PyJWKClient app/app.py && ! grep -q "\"HS256\"" app/app.py'

SERVICES="$(docker compose config --services 2>/dev/null)"
check "compose.yaml is valid"              U1.4 "run: docker compose config" test -n "$SERVICES"
for s in app db ldap keycloak; do
  check "compose.yaml defines service $s" U1.5 "add the $s service" grep -qx "$s" <<<"$SERVICES"
done
check "compose.yaml has no auth service"  U1.5 "remove the auth service (retire the HS256 issuer)" \
  bash -c "! grep -qx auth <<<'$SERVICES'"

check "docs/deployment.md mentions your STUDENT_ID" U1.6 "fill in the deployment note" \
  grep -q -- "$STUDENT_ID" docs/deployment.md

# ---------------------------------------------------------------------------
section "DNS (zone $ZONE)"

for name in reservas auth ldap informes; do
  lab=U1.3; [ "$name" = ldap ] && lab=U1.5; [ "$name" = informes ] && lab=U2.1
  check "$name.$ZONE → $IP" "$lab" "add the A record, raise the serial, reload named" \
    test "$(dig @127.0.0.1 "$name.$ZONE" +short 2>/dev/null | tail -n 1)" = "$IP"
done
check "PTR for $IP" U1.3 "check the reverse zone db.192.168.56" \
  test "$(dig @127.0.0.1 -x "$IP" +short 2>/dev/null)" = "despliegue.$ZONE."

# ---------------------------------------------------------------------------
section "Apache and Tomcat"

check "Tomcat answers on :8080"            U1.2 "sudo systemctl start tomcat10" \
  bash -c "[ \"\$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 http://127.0.0.1:8080/)\" = 200 ]"
check "lab CA exists at $CA"               U2.2 "create the lab CA in /etc/apache2/certs" test -r "$CA"
check "http://reservas → 301 to https"     U2.2 "add the Redirect on the :80 vhost" \
  test "$(http_code "http://reservas.$ZONE/")" = 301
check "https://reservas → 200 with the lab CA" U2.2 "check the :443 vhost and the certificate SAN" \
  test "$(http_code --cacert "$CA" "https://reservas.$ZONE/")" = 200
check "https://reservas sends HSTS"        U2.2 "Header always set Strict-Transport-Security" \
  bash -c "curl -sI --max-time 5 --cacert '$CA' 'https://reservas.$ZONE/' | grep -qi '^strict-transport-security'"
check "https://informes → 401 without password" U2.1 "Basic auth on Informes (.htaccess + AllowOverride AuthConfig)" \
  test "$(http_code --cacert "$CA" "https://informes.$ZONE/")" = 401

# Access logs must record the virtual host (%v), so Grafana can filter by name:
# {job="apache"} |= "<STUDENT_ID>" only matches lines that contain the host.
vhost_logs_ok() {
  local files lines
  files="$(grep -lE "^\s*ServerName\s+$1\s*$" "${APACHE_SITES:-/etc/apache2/sites-enabled}"/*.conf 2>/dev/null)"
  [ -n "$files" ] || return 1
  lines="$(grep -hE '^\s*CustomLog\s' $files)"
  [ -n "$lines" ] || return 1
  ! grep -vE 'vhost_combined|%v' <<<"$lines" | grep -q .
}
for name in reservas informes; do
  check "$name vhost logs use vhost_combined" U2.3 \
    "in every CustomLog of $name.conf use vhost_combined instead of combined, then reload apache2" \
    vhost_logs_ok "$name.$ZONE"
done

# ---------------------------------------------------------------------------
section "Reservas stack"

RUNNING="$(docker compose ps --status running --services 2>/dev/null)"
for s in app db ldap keycloak; do
  check "service $s is running" U1.5 "docker compose up -d $s" grep -qx "$s" <<<"$RUNNING"
done
check "old issuer is gone (nothing on :4000)" U1.5 "docker compose up -d --remove-orphans" \
  test "$(http_code http://127.0.0.1:4000/health)" = 000
check "app /health is ok"                  U1.4 "docker compose logs app" \
  bash -c "curl -s --max-time 5 http://127.0.0.1:3000/health | grep -q '\"ok\"'"
check "LDAP has user ana" U1.5 "check ldap/bootstrap.ldif was loaded" \
  docker compose exec -T ldap sh -c 'ldapsearch -x -H ldap://ldap:389 -D "cn=admin,dc=daw,dc=internal" -w "$LDAP_ADMIN_PASSWORD" -b "dc=daw,dc=internal" "(uid=ana)" uid | grep -q "^uid: ana"'

token() {
  curl -s --max-time 10 -X POST "http://127.0.0.1:8180/realms/daw/protocol/openid-connect/token" \
    -d "client_id=$1" -d grant_type=password -d username=ana -d password=ana-lab | json_get access_token
}
KC_REALM="$(http_code http://127.0.0.1:8180/realms/daw)"
if [ "$KC_REALM" = 200 ]; then
  ok "Keycloak realm daw answers on 127.0.0.1:8180"
  TOKEN="$(token bookings-api)"
  if [ -n "$TOKEN" ]; then
    ok "Keycloak issues a token for ana / bookings-api"
    CODE="$(http_code -X POST http://127.0.0.1:3000/bookings -H "Authorization: Bearer $TOKEN" \
      -H 'Content-Type: application/json' -d '{"guest_name":"check-u03","slot_at":"2026-12-16 00:00","notes":"check-u03"}')"
    check "a Keycloak token creates a booking (201)" U1.5 "JWT_ISSUER / JWT_AUDIENCE / JWKS_URL in .env, then docker compose up -d app" \
      test "$CODE" = 201
    PAYLOAD="$(python3 - "$TOKEN" <<'PY' 2>/dev/null
import sys, json, base64
p = sys.argv[1].split(".")[1]; p += "=" * (-len(p) % 4)
print(json.dumps(json.loads(base64.urlsafe_b64decode(p))))
PY
)"
    check "token has realm role developer" U1.5 "assign realm role developer to ana, then ask for a new token" \
      grep -q '"developer"' <<<"$PAYLOAD"
  else
    bad "Keycloak issues a token for ana / bookings-api" U1.5 "client bookings-api with Direct access grants, LDAP federation synced"
  fi
  ADMIN_TOKEN="$(token admin-api)"
  if [ -n "$ADMIN_TOKEN" ]; then
    check "a token for admin-api is rejected (401)" U1.5 "audience check: JWT_AUDIENCE=bookings-api" \
      test "$(http_code -X POST http://127.0.0.1:3000/bookings -H "Authorization: Bearer $ADMIN_TOKEN" \
        -H 'Content-Type: application/json' -d '{}')" = 401
  else
    bad "Keycloak issues a token for admin-api" U1.5 "create client admin-api with its Audience mapper"
  fi
else
  bad "Keycloak realm daw answers on 127.0.0.1:8180" U1.5 \
    "start keycloak; if you ran docker compose down, recreate realm daw (federation, clients, role)"
fi
check "a request without a token is rejected (401)" U1.5 "require_bearer must protect POST /bookings" \
  test "$(http_code -X POST http://127.0.0.1:3000/bookings -H 'Content-Type: application/json' -d '{}')" = 401

# ---------------------------------------------------------------------------
section "Log stack ($LOGSTACK_DIR)"

check "logstack compose.yaml and promtail.yml exist" U2.3 "create ~/logstack" \
  test -f "$LOGSTACK_DIR/compose.yaml" -a -f "$LOGSTACK_DIR/promtail.yml"
check "Promtail is ready on 127.0.0.1:9080" U2.3 "cd ~/logstack && docker compose up -d" \
  test "$(http_code http://127.0.0.1:9080/ready)" = 200
check "Promtail tails the Apache logs" U2.3 "mount /var/log/apache2 read-only, run Promtail as 0:0" \
  bash -c "curl -s --max-time 5 http://127.0.0.1:9080/targets | grep -q 'apache2/.*access.*\\.log'"
check "Grafana answers on 127.0.0.1:3001" U2.3 "cd ~/logstack && docker compose up -d grafana" \
  test "$(http_code http://127.0.0.1:3001/api/health)" = 200

# ---------------------------------------------------------------------------
printf '\n%s%d passed, %d failed%s\n' "$B" "$PASS" "$FAIL" "$N"
if [ "$FAIL" -eq 0 ]; then
  printf '%sREADY for Unit 3 (STUDENT_ID %s)%s\n' "$G" "$STUDENT_ID" "$N"
  exit 0
fi
printf '%sNOT READY. Fix these and run the script again:%s\n' "$R" "$N"
for f in "${FAILED[@]}"; do printf '  - %s\n' "$f"; done
exit 1
