# Reservas — deployment note

Fill this file as you complete each unit. It is evidence for the documentation criteria in LO1, LO2, LO3, LO4, LO5 and LO6.

**Your zone:** `<STUDENT_ID>.despliegue.internal`. This is a worked model of the note after Units 1 and 2: replace `<STUDENT_ID>` and every measured value with your own.

| Field | Value |
|-------|--------|
| STUDENT_ID | `<STUDENT_ID>` (write yours) |
| BASE_DOMAIN | `<STUDENT_ID>.despliegue.internal` |
| Server IP | `192.168.56.10` (host-only adapter `enp0s8`) |

## Goal

Reservas is a small booking board: a public HTML list of bookings plus a JSON API (`POST /bookings`, `POST /bookings/<id>/cancel`) that needs a Bearer token. It is published for the lab network under the name `reservas.<STUDENT_ID>.despliegue.internal` (A record to `192.168.56.10`). Users authenticate against Keycloak (realm `daw`), which federates the OpenLDAP directory; the app only validates the RS256 access token.

## Architecture

- **Host:** VirtualBox guest `despliegue`, Ubuntu Server 24.04.5 LTS, `192.168.56.10/24` on the host-only network. Reached from the laptop with `ssh despliegue@192.168.56.10`.
- **Package servers (systemd):**
  - Apache HTTP Server `apache2` 2.4.58, port 80 on all interfaces. Custom page: `/var/www/html/index.html` (name + `STUDENT_ID`).
  - Tomcat `tomcat10` 10.1, port 8080 on all interfaces. Default webapp in `/var/lib/tomcat10/webapps/ROOT`.
  - BIND 9.18 (`named`), listening on `127.0.0.1:53` and `192.168.56.10:53`. Authoritative for `<STUDENT_ID>.despliegue.internal` and `56.168.192.in-addr.arpa`.
- **Docker** `docker.io` 29.1.3 + Compose plugin `docker-compose-v2` 2.40.3. Compose project `reservas` in `~/reservas/compose.yaml`:

| Service | Image | Published port | Role |
|---------|-------|----------------|------|
| `app` | built from `./app` (Flask) | `127.0.0.1:3000` | Booking board and API |
| `db` | `mariadb:11` | none (internal 3306) | Bookings database, volume `db_data` |
| `ldap` | `osixia/openldap:1.5.0` | none (internal 389) | Directory `dc=daw,dc=internal` |
| `keycloak` | `quay.io/keycloak/keycloak:26.0` (`start-dev`) | `127.0.0.1:8180` | Identity provider, RS256 tokens |

- **Ports on `127.0.0.1` only:** 3000 (app) and 8180 (Keycloak). MariaDB and LDAP are not published at all. To use Keycloak from the laptop: `ssh -L 8180:127.0.0.1:8180 despliegue@192.168.56.10`.
- **Apache virtual hosts (Unit 2):** `reservas.<STUDENT_ID>.despliegue.internal` (`/var/www/reservas`) and `informes.<STUDENT_ID>.despliegue.internal` (`/var/www/informes`, Basic auth + `Require ip 192.168.56.0/24` via `.htaccess`). Port 80 redirects to HTTPS.
- **TLS:** terminated by Apache on 443 with a leaf signed by the lab CA (`/etc/apache2/certs/`), HSTS on the HTTPS responses. Certbot cannot issue for `.internal`.
- **Logs (Unit 2):** Compose project `~/logstack` (Loki, Promtail, Grafana on `127.0.0.1:3001`) ships `/var/log/apache2/*access*.log` and `*error*.log`.
- The old HS256 issuer (`auth`, port 4000) has been removed from Compose.

## DNS

Forward zone file: `/etc/bind/db.<STUDENT_ID>.despliegue.internal` (serial `2026121101`).
Reverse zone file: `/etc/bind/db.192.168.56` (serial `2026102901`).
Zones declared in `/etc/bind/named.conf.local`; options in `/etc/bind/named.conf.options`.

| Name | Type | Value | Purpose |
|------|------|-------|---------|
| `<STUDENT_ID>.despliegue.internal.` | NS | `ns1.<STUDENT_ID>.despliegue.internal.` | Name server of the zone |
| `ns1.<STUDENT_ID>.despliegue.internal.` | A | `192.168.56.10` | BIND on `despliegue` |
| `despliegue.<STUDENT_ID>.despliegue.internal.` | A | `192.168.56.10` | The guest itself |
| `reservas.<STUDENT_ID>.despliegue.internal.` | A | `192.168.56.10` | Booking board |
| `auth.<STUDENT_ID>.despliegue.internal.` | A | `192.168.56.10` | Identity provider (Keycloak) |
| `ldap.<STUDENT_ID>.despliegue.internal.` | A | `192.168.56.10` | Directory (added in lab U1.5) |
| `informes.<STUDENT_ID>.despliegue.internal.` | A | `192.168.56.10` | Informes site (added in lab U2.1) |
| `10.56.168.192.in-addr.arpa.` | PTR | `despliegue.<STUDENT_ID>.despliegue.internal.` | Reverse for `192.168.56.10` |

Recursion is allowed only for the ACL `lab { 127.0.0.1; 192.168.56.0/24; }` (`allow-recursion { lab; }`, `allow-transfer { none; }`), so the server answers its own zones to anyone but does not act as an open resolver that outsiders could abuse for amplification or cache poisoning. Names outside the zone are forwarded to `1.1.1.1` and `9.9.9.9`.

## JWT parameters

Issuer: Keycloak realm `daw`, clients `bookings-api` and `admin-api` (both public, Direct access grants on, each with an Audience mapper for its own client id). One realm authenticates both clients: the password is checked once, at Keycloak, never in the app. User federation: LDAP provider `ldap` → `ldap://ldap:389`, bind `cn=admin,dc=daw,dc=internal`, users DN `ou=people,dc=daw,dc=internal`, READ_ONLY. LDAP base DN: `dc=daw,dc=internal`. User `ana` has realm role `developer`.

| Parameter | Value |
|-----------|--------|
| Header | `Authorization: Bearer` |
| `iss` | `http://127.0.0.1:8180/realms/daw` |
| `aud` | `bookings-api` (token also lists `account`) |
| Algorithms allowed | `RS256` only |
| Key / secret source | JWKS `http://127.0.0.1:8180/realms/daw/protocol/openid-connect/certs` (the app fetches it inside Compose as `http://keycloak:8080/realms/daw/protocol/openid-connect/certs`) |
| Skew | 60 seconds |
| Roles required | `developer` (in `realm_access.roles`) |

Decoded access token for `ana` (client `bookings-api`): header `"alg": "RS256"`; payload `"iss": "http://127.0.0.1:8180/realms/daw"`, `"aud": ["bookings-api", "account"]`, `"azp": "bookings-api"`, `"preferred_username": "ana"`, `realm_access.roles` contains `developer`.

App configuration (`~/reservas/.env`, not committed): `JWT_ISSUER=http://127.0.0.1:8180/realms/daw`, `JWT_AUDIENCE=bookings-api`, `JWKS_URL=http://keycloak:8080/realms/daw/protocol/openid-connect/certs`. `require_bearer` in `app/app.py` uses `jwt.PyJWKClient(JWKS_URL)` and `jwt.decode(..., algorithms=["RS256"], issuer=JWT_ISSUER, audience=JWT_AUDIENCE, leeway=60)`.

## Steps performed

1. **Reach the guest (U1.1).** Host-only network `192.168.56.0/24`, OVA imported, adapter 2 on that network. Check: `ip -br addr` shows `192.168.56.10` on `enp0s8`; `ssh despliegue@192.168.56.10` works.
2. **Apache and Tomcat (U1.2).** `sudo apt install -y apache2 tomcat10 apache2-utils`; services `apache2` and `tomcat10` enabled. Custom page written to `/var/www/html/index.html`. Checks:
   - `curl -I http://127.0.0.1/` → `HTTP/1.1 200 OK`
   - `curl -I http://127.0.0.1:8080/` → `HTTP/1.1 200`
   - `ab -n 500 -c 10 http://127.0.0.1/` → `Requests per second: <your value> [#/sec] (mean)`
   - `ab -n 500 -c 10 http://127.0.0.1:8080/` → `Requests per second: <your value> [#/sec] (mean)`
3. **BIND (U1.3).** `sudo apt install -y bind9 bind9-utils bind9-dnsutils`; edited `/etc/bind/named.conf.options` (ACL `lab`, listen-on, recursion limit, forwarders) and `/etc/bind/named.conf.local` (two primary zones); wrote both zone files (`root:bind`, `644`). Checks: `sudo named-checkconf` (no output), `sudo named-checkzone <STUDENT_ID>.despliegue.internal /etc/bind/db.<STUDENT_ID>.despliegue.internal` → `loaded serial … OK`, `sudo named-checkzone 56.168.192.in-addr.arpa /etc/bind/db.192.168.56` → `loaded serial 2026102901 OK`, then `sudo systemctl reload named`.
4. **Docker and Reservas (U1.4).** `sudo apt install -y docker.io docker-compose-v2 git`, `sudo usermod -aG docker despliegue`, re-login. Cloned `https://github.com/adrifez/DAWEB-2026.git`, moved `reservas` to `~/reservas`, `cp .env.example .env` and set `STUDENT_ID`, `BASE_DOMAIN`, secrets. `cd ~/reservas && docker compose up -d --build`. Throwaway `docker run -d --name lab-httpd -p 127.0.0.1:8089:80 httpd:2.4`, checked with `curl -sI`, removed with `docker rm -f lab-httpd`.
5. **LDAP and Keycloak (U1.5).** Added `ldap IN A 192.168.56.10` to the forward zone and raised the serial to `2026111201`; `named-checkzone` + `systemctl reload named`. Added `ldap` (bootstrap `~/reservas/ldap/bootstrap.ldif`: `ou=people`, `ou=groups`, `ana`, `luis`, `cn=developers`) and `keycloak` services to `compose.yaml`; `LDAP_ADMIN_PASSWORD` and `KEYCLOAK_ADMIN_PASSWORD` in `.env`. `docker compose up -d ldap keycloak`. In the Keycloak admin console: realm `daw`, LDAP federation + **Sync all users**, clients `bookings-api` and `admin-api` with Audience mappers, realm role `developer` assigned to `ana`.
6. **Point the app at Keycloak (U1.5).** Replaced the HS256 check in `app/app.py` with JWKS/RS256, set `JWT_ISSUER`, `JWT_AUDIENCE`, `JWKS_URL` in `.env` and passed them in `compose.yaml`. `docker compose up -d --build app`.
7. **Retire the HS256 issuer (U1.5).** Removed the `auth` service from `compose.yaml`; `docker compose up -d --remove-orphans`. Port 4000 no longer answers.
8. **Current state check.** `docker compose ps` shows `app`, `db`, `ldap`, `keycloak` up and no `auth`.
9. **Virtual hosts and access control (U2.1).** Added `informes IN A 192.168.56.10` (serial raised). Wrote `/etc/apache2/sites-available/reservas.conf` and `informes.conf` (one `ServerName`, `DocumentRoot` and log pair each), `sudo a2ensite reservas.conf informes.conf`, `000-default.conf` left as the default. Password file `/etc/apache2/passwords` (`htpasswd -c -B`, group `www-data`, mode `640`). Informes rules in `/var/www/informes/.htaccess` (`AuthType Basic`, `Require valid-user` + `Require ip 192.168.56.0/24`), enabled with `AllowOverride AuthConfig`.
10. **HTTPS (U2.2).** Lab CA and leaf in `/etc/apache2/certs/` (`ca.cnf`, `server.cnf`, keys mode `600`), SAN with both names. `sudo a2enmod ssl headers`; `<VirtualHost *:443>` per site with `SSLCertificateFile`/`SSLCertificateKeyFile` and `Strict-Transport-Security "max-age=15552000"`; port 80 blocks now `Redirect permanent / https://…/`. `certbot certonly --webroot --dry-run` fails for `.internal`, as expected.
11. **Logs (U2.3).** `~/logstack/compose.yaml` + `promtail.yml` (labels `job`, `host` only; `/var/log/apache2` mounted read-only; Promtail as `0:0`). `docker compose up -d`; Grafana data source `http://loki:3100`; dashboard `apache-<STUDENT_ID>` with `{job="apache"} |= "<STUDENT_ID>"` and `{job="apache-error"}`.

## Verification tests

Run on `despliegue`.

| Test | Command or observation | Result |
|------|------------------------|--------|
| Reservas name | `dig @127.0.0.1 reservas.<STUDENT_ID>.despliegue.internal +short` | `192.168.56.10` |
| LDAP name | `dig @127.0.0.1 ldap.<STUDENT_ID>.despliegue.internal +short` | `192.168.56.10` |
| Reverse | `dig @127.0.0.1 -x 192.168.56.10 +short` | `despliegue.<STUDENT_ID>.despliegue.internal.` |
| Apache | `curl -I http://127.0.0.1/` | `HTTP/1.1 200 OK` |
| Tomcat | `curl -I http://127.0.0.1:8080/` | `HTTP/1.1 200` |
| App health | `curl -s http://127.0.0.1:3000/health` | `{"status":"ok","version":"0.1.0"}` |
| Directory | `docker compose exec ldap ldapsearch ... "(uid=ana)" cn mail` | `uid=ana,ou=people,dc=daw,dc=internal`, `cn: Ana`, `mail: ana@daw.internal` |
| Booking with Keycloak token | token from `/realms/daw/protocol/openid-connect/token` (`client_id=bookings-api`, `ana`), then `POST /bookings` with `Authorization: Bearer $TOKEN` | `{"guest_name":"Marta","id":…,"slot_at":"2026-11-12 13:00","status":"confirmed"}` |
| Token for the wrong audience | access token for `admin-api`, then `POST /bookings` | `401 {"error":"invalid_token","detail":"Audience doesn't match"}` |
| Old HS256 token | HS256 token signed with a shared secret, then `POST /bookings` | `401 {"error":"invalid_token", ...}` (no RS256 key matches) |
| Old issuer gone | `curl -sS -o /dev/null -w '%{http_code}\n' http://127.0.0.1:4000/health` | `000` (connection refused) |

## Rollback

- `docker compose down` (in `~/reservas`) stops and removes the containers and the network, but **keeps** the named volumes `db_data` (bookings) and `attachments`. `docker compose up -d` brings the same data back. Note: Keycloak has no volume, so after `down` the realm `daw` must be configured again.
- `docker compose down -v` also **destroys** the volumes: all bookings and attachments are lost. Only for a deliberate reset.
- To undo the last change I use `docker compose down` (never `-v`), restore the previous `compose.yaml`/`.env`/`app/app.py` (from Git or the `u1-jwt` / `u1-compose` snapshots), and `docker compose up -d`.
- Previous app image: before rebuilding, tag the working image (`docker tag reservas-app:latest reservas-app:prev`); to go back, set `image: reservas-app:prev` on `app` (or retag it as `latest`) and run `docker compose up -d app` without `--build`.
- DNS: restore the previous zone file, **increase** the serial (never decrease it), `named-checkzone`, `sudo systemctl reload named`.
- Whole guest: revert to the last VirtualBox snapshot (`u1-jwt`, then `u1-note`).
