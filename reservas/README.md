# Reservas — starting point for Unit 3

Module 0614 (Web Application Deployment). On the lab appliance this tree lives at `~/reservas` on `despliegue` (`192.168.56.10`).

This is the state of the project **after all the Unit 1 and Unit 2 labs**:

- Reservas runs in Docker Compose with MariaDB, **OpenLDAP** and **Keycloak** (lab U1.5).
- The app accepts only **RS256** tokens from Keycloak realm `daw`, verified with the realm JWKS. The old HS256 issuer (`auth`, port 4000) is gone.
- BIND serves your zone `<STUDENT_ID>.despliegue.internal` (labs U1.3, U1.5, U2.1).
- Apache publishes `reservas.` and `informes.<STUDENT_ID>.despliegue.internal` as name-based virtual hosts over HTTPS with the lab CA (labs U2.1, U2.2).
- Promtail, Loki and Grafana collect the Apache logs (lab U2.3, `../logstack`).

The files under `dns/` and `apache/` are **reference copies** of what lives on the host (`/etc/bind`, `/etc/apache2`, `/var/www`). Compose does not use them. Replace `<STUDENT_ID>` with your id before copying them.

## What is included

| Path | Role | Lab |
|------|------|-----|
| `app/` | Flask app: HTML list, `POST /bookings`, cancel, attachments; RS256/JWKS check | U1.4, U1.5 |
| `compose.yaml` | `app`, `db` (MariaDB), `ldap` (OpenLDAP), `keycloak` | U1.4, U1.5 |
| `ldap/bootstrap.ldif` | `dc=daw,dc=internal`: users `ana`, `luis`, group `developers` | U1.5 |
| `.env.example` | Ids, DB/LDAP/Keycloak passwords, `JWT_ISSUER`, `JWT_AUDIENCE`, `JWKS_URL` | U1.4, U1.5 |
| `dns/` | `named.conf.options`, `named.conf.local`, forward and reverse zone files → `/etc/bind/` | U1.3, U1.5, U2.1 |
| `apache/sites-available/` | `reservas.conf`, `informes.conf` (80 → 443 redirect, TLS, HSTS) → `/etc/apache2/sites-available/` | U2.1, U2.2 |
| `apache/certs/` | `ca.cnf`, `server.cnf` for the lab CA and the leaf → `/etc/apache2/certs/` | U2.2 |
| `apache/www/` | Document roots and the Informes `.htaccess` → `/var/www/` | U2.1 |
| `docs/deployment.md` | Deployment note, filled up to Unit 2 (model; use your own values) | U1.6 |
| `docs/openapi.yaml` | Draft API description (complete in Unit 5) | U5 |

Secrets are never in this repository: no `.env`, no private keys, no `/etc/apache2/passwords`.

## Configure `.env`

```bash
cd ~/reservas
cp .env.example .env
# STUDENT_ID=yourid
# BASE_DOMAIN=yourid.despliegue.internal
# DB_PASSWORD, DB_ROOT_PASSWORD, LDAP_ADMIN_PASSWORD, KEYCLOAK_ADMIN_PASSWORD — strong values
# JWT_ISSUER / JWT_AUDIENCE / JWKS_URL — keep the defaults from lab U1.5
```

Never commit `.env`.

## Start the stack (on `despliegue`)

```bash
docker compose up -d --build
docker compose ps
curl -s http://127.0.0.1:3000/health
curl -sI http://127.0.0.1:8180/ | head -n 1
```

Ports are published on **`127.0.0.1`** only: `3000` (app) and `8180` (Keycloak). MariaDB and LDAP are not published.

Keycloak has no volume. After `docker compose down` the realm is empty: recreate realm `daw`, the LDAP federation, the clients `bookings-api` and `admin-api` (with their Audience mappers) and the `developer` role for `ana`, as in lab U1.5. Use `docker compose up -d --build app` when you only need to rebuild the app.

### Login and create a booking (on `despliegue`)

```bash
TOKEN=$(curl -s -X POST "http://127.0.0.1:8180/realms/daw/protocol/openid-connect/token" \
  -d "client_id=bookings-api" -d "grant_type=password" \
  -d "username=ana" -d "password=ana-lab" \
| python3 -c 'import sys,json; print(json.load(sys.stdin)["access_token"])')

curl -s -X POST http://127.0.0.1:3000/bookings \
  -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"guest_name":"Marta","slot_at":"2026-11-12 13:00","notes":"keycloak"}'
```

Change `APP_VERSION` in `app/app.py` in Unit 5 to prove a deploy.

### Lab users (LDAP, through Keycloak)

| Username | Password | Realm role |
|----------|----------|------------|
| `ana` | `ana-lab` | `developer` |
| `luis` | `luis-lab` | — |

## Stop and roll back

```bash
docker compose down          # keeps volumes (bookings, attachments); Keycloak realm is lost
docker compose down -v       # destroys data — only when you mean it
```

## Out of scope for this repository

- Tomcat / `informes.war` (Unit 3)
- FTP / SFTP (Unit 4)
- GitHub Actions workflow (you write it in Unit 5)
- Real secrets in git
