# DAWEB-2026

Course repository for module 0614 (Web Application Deployment).

This branch holds the state students reach **after completing every Unit 1 and Unit 2 lab**. It is the starting point for the Unit 3 labs.

| Folder | Where it goes on `despliegue` | Contents |
|--------|-------------------------------|----------|
| `reservas/` | `~/reservas` | Reservas on Compose with OpenLDAP and Keycloak, plus reference copies of the BIND and Apache configuration. See [`reservas/README.md`](reservas/README.md). |
| `logstack/` | `~/logstack` | Loki, Promtail and Grafana for the Apache logs (lab U2.3). |

```bash
git clone https://github.com/adrifez/DAWEB-2026.git
mv ~/DAWEB-2026/reservas ~/reservas
mv ~/DAWEB-2026/logstack ~/logstack
```

Replace `<STUDENT_ID>` with your DNS-safe id in every file you copy to the host.

## Check that you are ready for Unit 3

`scripts/check-u03.sh` checks on `despliegue` that every Unit 1 and Unit 2 lab is in place and prints `OK` or `FAIL` with the lab to revisit.

```bash
mkdir -p ~/reservas/scripts
curl -fsSL https://raw.githubusercontent.com/adrifez/DAWEB-2026/main/scripts/check-u03.sh -o ~/reservas/scripts/check-u03.sh
bash ~/reservas/scripts/check-u03.sh
```
