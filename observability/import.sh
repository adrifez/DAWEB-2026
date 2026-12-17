#!/usr/bin/env bash
# import.sh — load the operations dashboard and the three alert rules.
# Run on despliegue, as despliegue, from this directory:
#   ./import.sh
# Grafana must already be up on 127.0.0.1:3001 (lab U2.3), with a Loki data source.

set -euo pipefail

DIR=$(cd "$(dirname "$0")" && pwd)
RESERVAS_DIR=${RESERVAS_DIR:-$HOME/reservas}
GRAFANA=${GRAFANA:-http://127.0.0.1:3001}
GRAFANA_AUTH=${GRAFANA_AUTH:-admin:admin}

if [ ! -f "$RESERVAS_DIR/.env" ]; then
  echo "No $RESERVAS_DIR/.env" >&2
  exit 1
fi
STUDENT_ID=$(grep -E '^STUDENT_ID=' "$RESERVAS_DIR/.env" | tail -n 1 | cut -d= -f2- | tr -d '"')
if ! [[ "$STUDENT_ID" =~ ^[a-z0-9-]+$ ]]; then
  echo "STUDENT_ID in .env must be lowercase letters, digits and hyphens. Got: $STUDENT_ID" >&2
  exit 1
fi

export DIR STUDENT_ID GRAFANA GRAFANA_AUTH
python3 - <<'PY'
import json, os, urllib.error, urllib.request, base64

directory = os.environ["DIR"]
student = os.environ["STUDENT_ID"]
grafana = os.environ["GRAFANA"].rstrip("/")
auth = "Basic " + base64.b64encode(os.environ["GRAFANA_AUTH"].encode()).decode()
uid = f"ops-{student}"[:40]
folder_uid = f"ops-{student}-alerts"[:40]

def call(method, path, body=None, ok=(200, 201)):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(grafana + path, data=data, method=method)
    req.add_header("Authorization", auth)
    req.add_header("X-Disable-Provenance", "true")
    if body is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            raw = response.read().decode()
            return response.status, json.loads(raw) if raw else {}
    except urllib.error.HTTPError as error:
        detail = error.read().decode()
        if error.code not in ok:
            raise SystemExit(f"{method} {path} -> {error.code} {detail}")
        try:
            parsed = json.loads(detail) if detail else {}
        except json.JSONDecodeError:
            parsed = {"raw": detail}
        return error.code, parsed

code, _ = call("GET", "/api/health")
if code != 200:
    raise SystemExit(f"Grafana is not answering on {grafana}")

_, sources = call("GET", "/api/datasources")
loki = [d for d in sources if d.get("type") == "loki"]
if not loki:
    raise SystemExit("No Loki data source. Add one as in lab U2.3, URL http://loki:3100, then run this again.")
chosen = next((d for d in loki if d.get("name") == "Loki"), None)
if chosen is None:
    chosen = next((d for d in loki if d.get("isDefault")), loki[0])
loki_uid = chosen["uid"]
print(f"Using Loki data source {chosen['name']!r} (uid {loki_uid})")

with open(os.path.join(directory, "ops-dashboard.json")) as handle:
    dash = json.load(handle)
dash.pop("__inputs", None)
dash.pop("id", None)
dash.pop("version", None)
text = json.dumps(dash).replace("${DS_LOKI}", loki_uid)
dash = json.loads(text)
dash["uid"] = uid
dash["title"] = f"ops-{student}"
status, result = call("POST", "/api/dashboards/db", {"dashboard": dash, "overwrite": True, "message": "guided session import"})
print(f"Dashboard {dash['title']} -> {result.get('url', result.get('status'))}")

folder_status, _ = call("POST", "/api/folders", {"uid": folder_uid, "title": f"ops-{student} alerts"}, ok=(200, 201, 409, 412))
if folder_status not in (200, 201, 409, 412):
    raise SystemExit(f"Could not create the alert folder (HTTP {folder_status})")

with open(os.path.join(directory, "alert-rules.json")) as handle:
    rules = json.load(handle)
for rule in rules:
    raw = json.dumps(rule).replace("LOKI_UID", loki_uid).replace("FOLDER_UID", folder_uid)
    rule = json.loads(raw)
    status, result = call("POST", "/api/v1/provisioning/alert-rules", rule, ok=(200, 201, 400, 409))
    if status in (400, 409) and "conflict" in json.dumps(result).lower():
        status, result = call("PUT", "/api/v1/provisioning/alert-rules/" + rule["uid"], rule)
    elif status not in (200, 201):
        raise SystemExit(f"Alert {rule['title']} was not saved (HTTP {status} {result})")
    print(f"Alert {rule['title']} -> {status}")

print(f"Open the dashboard ops-{student}. Refresh the browser if it was already open.")
PY
