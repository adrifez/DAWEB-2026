#!/usr/bin/env bash
# setup.sh — make the unit 2 VM ready for the guided operations session.
# Run on despliegue:  sudo bash setup.sh
#
# Adds the vhost_timed log format (vhost_combined plus %D) and forwards
# Reservas HTTPS to the Compose app on 127.0.0.1:3000. Informes is left as
# the Apache site from unit 2. Copies of the vhost files are kept as
# *.bak-guided. Never runs docker compose down.

set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "Run as root: sudo bash setup.sh" >&2
  exit 1
fi

if [ -n "${SUDO_USER:-}" ]; then
  USER_HOME=$(getent passwd "$SUDO_USER" | cut -d: -f6)
else
  USER_HOME=$HOME
fi
RESERVAS_DIR=${RESERVAS_DIR:-$USER_HOME/reservas}
SITES=/etc/apache2/sites-available

if [ ! -f "$RESERVAS_DIR/.env" ]; then
  echo "No $RESERVAS_DIR/.env. Finish lab U1.4 first." >&2
  exit 1
fi

backup() {
  local f=$1
  if [ ! -f "$f.bak-guided" ]; then
    cp -a "$f" "$f.bak-guided"
    echo "Backed up $f"
  fi
}

for f in "$SITES/reservas.conf" "$SITES/informes.conf"; do
  [ -f "$f" ] || { echo "missing $f" >&2; exit 1; }
  backup "$f"
done

echo "Writing vhost_timed"
cat > /etc/apache2/conf-available/vhost-timed.conf <<'EOF'
# vhost_combined plus %D: time taken to serve the request, in microseconds.
LogFormat "%v:%p %h %l %u %t \"%r\" %>s %O \"%{Referer}i\" \"%{User-Agent}i\" %D" vhost_timed
EOF
a2enconf vhost-timed >/dev/null

python3 - "$SITES" <<'PY'
import pathlib, re, sys
sites = pathlib.Path(sys.argv[1])
for name in ("reservas.conf", "informes.conf"):
    path = sites / name
    if not path.exists():
        sys.exit(f"missing {path}")
    text = path.read_text()
    new = re.sub(r"(CustomLog\s+\S+\s+)vhost_combined\b", r"\1vhost_timed", text)
    if new == text and "vhost_timed" not in text:
        sys.exit(f"{path} has no vhost_combined CustomLog to switch")
    if new != text:
        path.write_text(new)
        print(f"CustomLog format set in {path.name}")
    else:
        print(f"CustomLog already vhost_timed in {path.name}")

path = sites / "reservas.conf"
text = path.read_text()
match = re.search(r"<VirtualHost \*:443>.*?</VirtualHost>", text, re.S)
if not match:
    sys.exit("reservas.conf has no <VirtualHost *:443>")
block = match.group(0)
if "ProxyPass" not in block:
    if "ErrorLog" not in block:
        sys.exit("reservas.conf 443 vhost has no ErrorLog line to insert ProxyPass before")
    new_block = block.replace(
        "ErrorLog",
        "ProxyPass        / http://127.0.0.1:3000/\n"
        "    ProxyPassReverse / http://127.0.0.1:3000/\n\n"
        "    ErrorLog",
        1,
    )
    path.write_text(text.replace(block, new_block, 1))
    print("Reservas HTTPS now forwards to 127.0.0.1:3000")
else:
    print("Reservas HTTPS already forwards to the app")
PY

a2enmod proxy proxy_http >/dev/null

if ! apache2ctl configtest; then
  echo "Apache config test failed. Restoring *.bak-guided" >&2
  for f in "$SITES/reservas.conf" "$SITES/informes.conf"; do
    [ -f "$f.bak-guided" ] && cp -a "$f.bak-guided" "$f"
  done
  exit 1
fi
systemctl reload apache2

if ! command -v ab >/dev/null 2>&1; then
  apt-get update -qq && apt-get install -y apache2-utils
fi

if ! curl -sf --max-time 5 http://127.0.0.1:3000/health | grep -q '"ok"'; then
  echo "Starting the Reservas app"
  (cd "$RESERVAS_DIR" && docker compose start app) \
    || (cd "$RESERVAS_DIR" && docker compose up -d app)
fi

STUDENT_ID=$(grep -E '^STUDENT_ID=' "$RESERVAS_DIR/.env" | tail -n 1 | cut -d= -f2- | tr -d '"')
CA=/etc/apache2/certs/lab-ca.crt
CODE=$(curl -s -o /tmp/guided-health.json -w '%{http_code}' --max-time 10 --cacert "$CA" \
  "https://reservas.${STUDENT_ID}.despliegue.internal/health" || true)
echo "Reservas /health through Apache: HTTP $CODE"
cat /tmp/guided-health.json 2>/dev/null || true
echo
if [ "$CODE" != 200 ]; then
  echo "Reservas did not answer 200 through Apache. Check docker compose ps in $RESERVAS_DIR." >&2
  exit 1
fi
LINE=$(tail -n 1 /var/log/apache2/reservas-ssl-access.log || true)
echo "Last access line: $LINE"
case $LINE in
  *' '[0-9]*) echo "setup.sh done. The line ends with a duration." ;;
  *) echo "The access line has no duration yet. Reload Apache and request /health again." >&2; exit 1 ;;
esac
