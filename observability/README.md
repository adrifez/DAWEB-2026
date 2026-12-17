# Operations dashboard — guided session

Files for the guided session. The session guide itself is on Moodle.

| File | Role |
| --- | --- |
| `setup.sh` | On `despliegue`, as root. Adds the duration to the Apache log and puts Reservas behind Apache. |
| `import.sh` | On `despliegue`, as `despliegue`. Loads the dashboard and the three alert rules into Grafana, bound to the Loki data source. |
| `ops-dashboard.json` | The dashboard. `import.sh` fills in the data source. Do not paste this file into Grafana by hand. |
| `alert-rules.json` | The three rules. `import.sh` loads them. |
| `traffic.sh` | Normal traffic, and one incident at a time. |

On `despliegue`:

```bash
mkdir -p ~/observability
cd ~/observability
base=https://raw.githubusercontent.com/adrifez/DAWEB-2026/main/observability
for f in setup.sh import.sh traffic.sh ops-dashboard.json alert-rules.json; do
  curl -fsSL -O "$base/$f"
done
chmod +x setup.sh import.sh traffic.sh
sudo bash setup.sh
./import.sh
```
