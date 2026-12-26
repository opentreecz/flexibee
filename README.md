# ABRA Flexi (FlexiBee) server in Docker, with an external PostgreSQL over TLS

[![CI / CD](https://github.com/opentreecz/flexibee/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/opentreecz/flexibee/actions/workflows/ci.yml)
[![Shell line coverage](https://img.shields.io/endpoint?url=https%3A%2F%2Fgithub.com%2Fopentreecz%2Fflexibee%2Freleases%2Flatest%2Fdownload%2Fcoverage-badge.json)](https://github.com/opentreecz/flexibee/releases/latest/download/coverage.json)
[![Latest release](https://img.shields.io/github/v/release/opentreecz/flexibee?sort=date)](https://github.com/opentreecz/flexibee/releases/latest)

Two self-contained Compose stacks that run ABRA Flexi Server against PostgreSQL
in a **separate container**, with the database link encrypted:

| | directory | how the DB link is encrypted | desktop client | REST API |
|---|---|---|---|---|
| **pgbouncer variant** | `.` (repo root) | pgbouncer terminates TLS inside the flexibee container and re-encrypts to postgres | **works** | works |
| **direct-tls variant** | `direct-tls/` | FlexiBee's own pgjdbc talks TLS straight to postgres, no proxy | works with `PG_TLS_ENFORCE=pools`, and then the client's own SQL hop is unencrypted | works |

Both stacks: Debian 12 + Temurin JRE 11 + the official FlexiBee `.deb`,
PostgreSQL 15 in its own container with a self-signed certificate, TLS required
in `pg_hba.conf`.

Pick the **pgbouncer variant** unless you only ever use the REST API.

Recent fixes and the reasoning behind the odd-looking bits are in
[`CHANGELOG.md`](CHANGELOG.md).

---

## Requirements

- Docker with Compose v2 or newer. Published images target Linux x86-64.
- For local builds: BuildKit, ~1 GB per image and a ~280 MB FlexiBee `.deb` download
- A FlexiBee licence (the desktop client asks for it on first run)
- Debian 12 base is mandatory: FlexiBee needs Java 11, which Debian 13 no longer
  ships, and bookworm's PostgreSQL 15 sits inside FlexiBee's supported 13–17 range.

## Quick start

### Run a published release with Docker Compose

In a **new directory**, download the [latest release](https://github.com/opentreecz/flexibee/releases/latest)
and generate a database password once. The Compose file pins both images to
that tested release. For direct TLS, download `compose-direct-tls.yml` instead
and save it as `compose.yml`.

```bash
curl -fL https://github.com/opentreecz/flexibee/releases/latest/download/compose.yml -o compose.yml
umask 077
printf 'PGPASSWORD=%s\n' "$(openssl rand -hex 32)" > .env
docker compose up -d
docker compose logs -f flexibee
```

To upgrade, download the new Compose file into the same directory and run
`docker compose up -d` again. Keep the existing `.env` and volumes.

For offline use, download `images.tar.gz` and the matching Compose file from
the **same release**. Run `docker load -i images.tar.gz` before
`docker compose up -d --pull never`.

### Build locally with Docker Compose

From a checkout of this repository, in the root or `direct-tls/`:

```bash
cp .env.example .env          # then edit PGPASSWORD
docker compose up -d --build
docker compose logs -f flexibee
```

### Connect

Wait for `[entrypoint] supervising`, then start the desktop client and connect to
`127.0.0.1:5434` (or the host's address if you set `FLEXIBEE_BIND=0.0.0.0`).
On a fresh database you must, in this order:

1. accept the server's self-signed certificate,
2. create the `admin` user,
3. paste the licence,
4. create or restore a company.

The web UI / REST API is on the same port: `https://127.0.0.1:5434/`.

### Run the pgbouncer images with Docker directly

For a fresh installation, keep the same password for both containers and
save it for later recreation. The database is reachable only on the Docker
network. The app waits for it to start.

```bash
export PGPASSWORD="$(openssl rand -hex 32)"
docker network create flexibee
docker run -d --name flexibee-db --network flexibee --network-alias postgres \
  -e POSTGRES_USER=dba -e POSTGRES_PASSWORD="$PGPASSWORD" \
  -e POSTGRES_INITDB_ARGS="--encoding=UTF8 --locale=cs_CZ.utf8" \
  -e POSTGRES_HOST_AUTH_METHOD=md5 -e PG_PASSWORD_ENCRYPTION=md5 \
  -v flexibee-postgres:/var/lib/postgresql/data \
  ghcr.io/opentreecz/flexibee:latest-postgres
docker run -d --name flexibee --network flexibee --stop-timeout 90 \
  -e PGPASSWORD -p 127.0.0.1:5434:5434 \
  -v flexibee-data:/var/lib/flexibee -v flexibee-etc:/etc/flexibee \
  ghcr.io/opentreecz/flexibee:latest
docker logs -f flexibee
```

## Images, tests and automated releases

[GitHub Actions](.github/workflows/ci.yml) tests pull requests and publishes
on successful pushes to `main`, every Monday at **04:17 UTC**, and manual
runs on `main`. Weekly builds pick up new ABRA releases even without a Git
commit. Each Git tag uses the installed package version and workflow run
number, for example `v2026.8.5-r1`. A new build of the same upstream version
gets its own tag.

| `ghcr.io/opentreecz/flexibee` | Rolling tag | Example release tag |
|---|---|---|
| pgbouncer app | `latest` | `v2026.8.5-r1` |
| pgbouncer database | `latest-postgres` | `v2026.8.5-r1-postgres` |
| direct TLS app | `latest-direct-tls` | `v2026.8.5-r1-direct-tls` |
| direct TLS database | `latest-direct-tls-postgres` | `v2026.8.5-r1-direct-tls-postgres` |

Run `bash tests/ci.sh` from the repository root with Bash, ShellCheck,
Docker BuildKit, Compose, jq, OpenSSL and curl. It checks shell syntax,
tests configuration, database bootstrap and TLS policy, builds all four
images, then runs the release Compose files with temporary databases.
Both stacks must serve HTTPS, have a valid central schema and encrypted
database sessions, and shut down cleanly.

The coverage badge shows the latest release's **Bash unit-test line coverage**.
kcov measures the eight entrypoint and PostgreSQL scripts, with a combined
minimum of 60%. The Docker smoke tests run separately. Local results are in
`dist/coverage.json` and `dist/reports/`.

Only the publish job can write packages and releases. It loads the tested
images, pushes the versioned tags, pulls them back to check their image IDs,
then updates rolling tags. The GitHub Release links to the run and includes
both Compose files, the Docker image archive, coverage JSON and Cobertura XML. The workflow uses
`GITHUB_TOKEN`. For anonymous pulls, the package owner must set the GHCR
package visibility to **Public** after initial publication.

[Dependabot](.github/dependabot.yml) opens weekly PRs for GitHub Actions
and Docker base images. PostgreSQL major upgrades require a separate data
migration. FlexiBee itself follows the vendor download at build time.

## Ports

| port | who listens | notes |
|---|---|---|
| 5434 | FlexiBee (HTTPS + `mini-rmi` + the JDBC relay) | published on the host; `FLEXIBEE_PORT` |
| 5435 | pgbouncer, on container loopback only | root variant only; **must stay 5435**, FlexiBee looks for its database there |
| 5432 | postgres, container network only | never published |

`FLEXIBEE_PORT` deliberately sets the container **and** host port to the same
number: FlexiBee hands desktop clients a JDBC URL containing its own
`defaultPort`, so a host-side remap would break the client's database relay.
Change `FLEXIBEE_PORT` (e.g. to 5436) if you want to run both stacks at once —
otherwise the second stack fails to bind.

## Configuration

Everything lives in `.env` (never committed; `.env.example` is the template).

### Common

| variable | default | meaning |
|---|---|---|
| `PGUSER` / `PGPASSWORD` | `dba` / — | database role FlexiBee and the bootstrap use; **required** |
| `FLEXIBEE_VERSION` | `latest` | check ABRA on each build, or pin a release such as `2026.8.5` for [version matching](#version-matching) |
| `FLEXIBEE_DEB_URL` | empty (automatic) | optional HTTP(S) package URL; takes precedence over `FLEXIBEE_VERSION` |
| `FLEXIBEE_PORT` | `5434` | container and host port, see above |
| `FLEXIBEE_BIND` | `127.0.0.1` | host interface to publish on; use `0.0.0.0` to expose on the network |
| `FLEXIBEE_FORCE_HTTPS` | `redirect` | `no` \| `redirect` \| `yes` |
| `FLEXIBEE_STOP_TIMEOUT` | root 60, direct-tls 75 | seconds the JVM gets to shut down; keep the sum below `stop_grace_period` (90 s) |

### pgbouncer variant only

| variable | default | meaning |
|---|---|---|
| `PGBOUNCER_POOL_MODE` | `session` | must stay `session`: FlexiBee runs `CREATE DATABASE` per company |
| `PGBOUNCER_AUTH_TYPE` | `md5` | must be `md5` or `trust`, see [The desktop client and the JDBC relay](#the-desktop-client-and-the-jdbc-relay) |
| `PGBOUNCER_AUTH_QUERY` | `SELECT usename, passwd FROM pg_shadow WHERE usename = $1` | lets pgbouncer authenticate the per-company users FlexiBee creates at runtime |
| `PGBOUNCER_SERVER_TLS_SSLMODE` | `require` | TLS for pgbouncer → postgres; `verify-full` also needs a CA file |
| `PGBOUNCER_DEFAULT_POOL_SIZE` | `25` | |
| `POSTGRES_HOST_AUTH_METHOD` | `md5` | initdb-time only; `md5`, not `scram-sha-256` — see the relay section |
| `PG_PASSWORD_ENCRYPTION` | `md5` | verifier format for passwords created from now on |

### direct-tls variant only

| variable | default | meaning |
|---|---|---|
| `PGJDBC_VERSION` | `42.7.4` | minimum pgjdbc for legacy packages; newer bundled drivers are kept. Empty = always use the bundled driver |
| `PGSSLMODE` | `require` | for the entrypoint's own `psql` calls |
| `REQUIRE_TLS` | `1` | require TLS in server JDBC URLs and check the resulting database sessions |
| `PG_TLS_ENFORCE` | `1` | TLS policy in `pg_hba.conf`: `1` all TCP, `pools` all except the relay's per-company users, `0` none. See [TLS modes in direct-tls](#tls-modes-in-direct-tls) |
| `PG_TLS_STRICT_ROLE` | `PGUSER` | the role that must never fall back to plaintext in `pools` mode |
| `POSTGRES_HOST_AUTH_METHOD` | `scram-sha-256` | initdb-time only; must be `md5` for `pools` |
| `PG_PASSWORD_ENCRYPTION` | `scram-sha-256` | must be `md5` for `pools` |

`PG_TLS_ENFORCE` is re-applied on **every** start, so toggling it takes effect
after `docker compose up -d` — the data volume does not have to be recreated.
`POSTGRES_HOST_AUTH_METHOD` is not like that: it is an initdb-time setting and
only applies to a fresh postgres volume.

### Image defaults (rarely changed)

Set as `ENV` in the Dockerfiles, override in Compose only if you know why.

| variable | default | meaning |
|---|---|---|
| `PGHOST` / `PGPORT` | `postgres` / `5432` | upstream database the stack talks to |
| `FLEXIBEE_CENTRAL_DB` | `centralServer` | FlexiBee's metadata database, created on first start |
| `WAIT_FOR_DB_TIMEOUT` | `60` | seconds the entrypoint waits for the database before giving up |
| `PGBOUNCER_LISTEN_ADDR` / `PGBOUNCER_LISTEN_PORT` | `127.0.0.1` / `5435` | root variant; **must stay 5435**, FlexiBee looks for its database there |
| `PGBOUNCER_MAX_CLIENT_CONN` | `200` | root variant |
| `PGBOUNCER_STOP_TIMEOUT` | `15` | seconds pgbouncer gets to finish sessions on shutdown |
| `PG_TLS_PLAINTEXT_METHOD` | `md5` | auth method for the plaintext rule in `PG_TLS_ENFORCE=pools`; the relay understands only `md5` and `trust` |
| `TLS_CN` / `TLS_DAYS` | `postgres` / `3650` | subject and lifetime of the generated postgres certificate; mount your own at `/etc/postgresql/tls` to override |

---

## How it works

### FlexiBee reaches the database over two different code paths

1. **Its own connection pools** (REST API, Hibernate, restore, upgrades) use
   pgjdbc. In direct-tls, the [server JDBC adapter](direct-tls/RequireTlsDriver.java)
   corrects FlexiBee's explicit `sslmode=disable` when `REQUIRE_TLS=1`.
2. **The desktop client's SQL** is *relayed by FlexiBee itself*:
   `cz.winstrom.net.server.tcp.JDBCServer` accepts the client on port 5434 and
   forwards the PostgreSQL wire protocol to the database over a plain
   `java.net.Socket`. There is no SSL code in that relay and no setting for it.

Everything awkward about these stacks follows from path 2.

### The desktop client and the JDBC relay

The relay has two hard constraints:

- **No TLS.** Against a TLS-only database it fails with
  `pg_hba.conf rejects connection ... no encryption`, and FlexiBee then misreads
  postgres's `ErrorResponse` as an auth-method integer:
  `Unexpected response (authentication method) from backend 1397113172`
  (`0x53464154` = `SFAT`, i.e. the `S` field code plus `FATAL`).
- **No SCRAM.** It implements only auth methods 0 (trust) and 5 (md5).

It also authenticates as the **per-company database user** FlexiBee creates
(`WSDatabaseUtil: DB user 'admin' created`), not as `PGUSER`.

Hence the pgbouncer variant's configuration:

- pgbouncer listens on container loopback in plaintext (only FlexiBee can reach
  it) and re-encrypts to postgres → the relay's traffic never leaves the
  container unencrypted;
- `auth_type = md5` because the relay cannot do SCRAM;
- `auth_query` + `auth_user`, because `userlist.txt` only contains `PGUSER` and
  the per-company users are created at runtime — without it, opening a company
  dies with pgbouncer's `no such user: admin` / `password authentication failed`;
- `password_encryption = md5` and `hostssl ... md5` in the database, because
  pgbouncer cannot answer an md5 client challenge from a SCRAM verifier.

Trade-off: verifiers on the server are md5 rather than scram-sha-256. The wire is
TLS-encrypted regardless. Set both `POSTGRES_HOST_AUTH_METHOD` and
`PG_PASSWORD_ENCRYPTION` to `scram-sha-256` if you only use the REST API.

### TLS modes in direct-tls

There is nothing to terminate TLS locally in this variant, so `pg_hba.conf` has
to decide who may connect in plaintext. `PG_TLS_ENFORCE` takes three values:

| mode | `pg_hba.conf` effect | desktop client | FlexiBee's own pools |
|---|---|---|---|
| `1` (default) | `hostssl` everywhere + `hostnossl all all all reject` | **fails** | TLS, enforced |
| `pools` | `hostssl` everywhere + `hostnossl all <PGUSER> all reject` + `host all all all md5` | works | TLS, enforced |
| `0` | plain `host` rules | works | TLS if the driver asks, **not enforced** |

`pools` is the useful middle ground: FlexiBee's pools authenticate as `PGUSER`
and are rejected if they ever try plaintext, while the relay - which always
authenticates as a per-company user - is allowed through unencrypted. First match
wins in `pg_hba.conf`, which is what makes the split work.

It requires md5 verifiers (`PG_PASSWORD_ENCRYPTION=md5`, plus
`POSTGRES_HOST_AUTH_METHOD=md5` on a fresh volume), because the relay speaks only
auth methods 0 and 5.

Verified behaviour in `pools` mode, from inside the flexibee container:

```
dba,      plaintext  -> FATAL: pg_hba.conf rejects connection ... no encryption
dba,      TLS        -> dba|t
company,  plaintext  -> relprobe|f      <- the desktop-client relay hop
company,  TLS        -> relprobe|t
wrong password       -> FATAL: password authentication failed
[entrypoint] TLS confirmed: 3/3 FlexiBee database connections encrypted
```

What you give up: the desktop client's SQL travels unencrypted between the two
containers. If that is unacceptable, use the pgbouncer variant, where the same
traffic is encrypted from the container boundary onwards.

### The server's HTTPS certificate lives in the database

FlexiBee generates a self-signed certificate (`CN=ABRA Flexi Server Self-signed
Certificate`) and stores the whole JKS keystore — alias `winstrom`, recognisable
by its `feedfeed` magic bytes — in `centralServer.cscert`.

Consequences:

- it survives image rebuilds, but **not** a new or emptied postgres volume;
- it is not in `/etc/flexibee`, and mounting a certificate there changes nothing;
- the desktop client pins the certificate it first saw
  (`cz.winstrom.client.RemoteCertificateVerifier`). A running client that meets a
  different one fails with `different certificates` and must be restarted; if the
  server is simply down you get `peer not authenticated` instead, which is a dead
  port, not a certificate problem.

### Central database bootstrap

On a stock install FlexiBee creates `centralServer` and its schema inside the
cluster it installs locally. With an external database that step never runs, so
the entrypoint does it: creates the database, applies `cscreate-pg10plus.sql` and
`cscreate.sql` from the shipped `winstrom-sql-*.jar` (substituting `%admin%`,
dropping the `default_with_oids` line that PostgreSQL 12 removed), then registers
the version in `dbversion`. The version is derived at runtime as the highest
`csupgradeN.sql` in the jar, mirroring what FlexiBee does, rather than hardcoded.

Without this the server aborts with `database "centralServer" does not exist` or
`relation "dbversion" does not exist`.

### No PostgreSQL server in the app image

The `.deb` hard-depends on a server:

```
Depends: ... postgresql-17 | postgresql-16 | postgresql-15 | postgresql-14 | postgresql-13,
         postgresql-contrib-17 | ... , postgresql-client-common
```

Installing that literally dragged in `postgres`, `initdb`, `pg_ctl`,
`postgresql-contrib` and (through postgres's JIT support) LLVM — ~250 MB of a
database engine that must never run, in the container that is not supposed to
host it. Instead the build creates an **equivs stub** package that `Provides:
postgresql-15, postgresql, postgresql-contrib-15, postgresql-contrib`, and
installs only `postgresql-client-15` for real, because the entrypoint bootstraps
the schema with `psql`. The build fails if a server reappears:

```dockerfile
! command -v postgres; \
! command -v initdb
```

Result: no `postgres`, `postmaster`, `initdb`, `pg_ctl`, `pg_createcluster` or
`pg_dropcluster` anywhere in the image, `dpkg -C` clean, 1.07 GB → 819 MB.

### Shutdown

`/etc/init.d/flexibee stop` **does not stop the JVM** unless `ps` exists: its
`d_stop()` only kills the process when `WinStrom_detectRunning()` confirms it,
and that helper shells out to `ps <pid>`. Debian slim images have no `procps`, so
the stop silently did nothing except delete the pidfile — and the JVM was then
SIGKILLed by the container runtime, aborting whatever it was doing. A company
restore interrupted that way leaves a half-created database behind and postgres
logs `unexpected EOF on client connection with an open transaction`.

The entrypoints therefore install `procps` **and** signal the JVM themselves,
watching the pid rather than the pidfile, logging progress every 15 s, and
escalating to `SIGKILL` with an explicit warning only after
`FLEXIBEE_STOP_TIMEOUT`. A clean stop now takes ~5 s and exits 0.

---

## Operations

```bash
docker compose logs -f flexibee            # application log is on stdout
docker compose stop                        # graceful; ~5 s for the JVM
docker compose restart flexibee
docker compose down                        # keep data
docker compose down -v                     # DELETE the databases and the server certificate
docker exec flexibee-flexibee-1 sh -c 'DISABLE_DB=1 /etc/init.d/flexibee status'
```

Toggling TLS enforcement in direct-tls: set `PG_TLS_ENFORCE` (and `REQUIRE_TLS`)
in `direct-tls/.env`, then `docker compose up -d`. No volume recreation needed.

### Upgrading FlexiBee

For prebuilt images, follow the [published release instructions](#run-a-published-release-with-docker-compose).
The following build settings apply to a local checkout.

Both stacks default to `FLEXIBEE_VERSION=latest`. If you already have a `.env`,
replace any old version pin with `latest` and leave `FLEXIBEE_DEB_URL` empty.
From the chosen stack's directory, build and start the updated image:

```bash
docker compose build flexibee
docker compose up -d
docker compose exec flexibee dpkg-query -W flexibee
```

Each build (including standalone `docker build .`) checks the
[Debian server package](https://www.flexibee.eu/download/latest/deb/) linked
from [ABRA's download page](https://flexibee.eu/download). BuildKit reuses the
installation layer when the package is unchanged. No `--no-cache` is needed.
Restarting an existing container does not check for updates. Company databases
are upgraded automatically on server startup (`Starting companies upgrade`).

To stay on a specific release, set `FLEXIBEE_VERSION=2026.8.5` in `.env` or use
`docker build --build-arg FLEXIBEE_VERSION=2026.8.5 .`. The build derives the
release series (`2026.8`) from the pin. Set `FLEXIBEE_DEB_URL` only to override
the package location.

### Version matching

The desktop client and the server must be the same release. If they differ the
client downloads the server's jars into `~/.winstrom/cache` and restarts itself:

```
Client version '2026.4.11' is different from server '2026.4.10' => Downloading jars from server.
```

To avoid this delay, update the desktop client alongside the server or pin
`FLEXIBEE_VERSION` to the installed client release.

### Backups

`docker compose down -v` destroys everything, including the server certificate in
`cscert`. Back up the postgres volume, or use the client's own company backup,
which produces the file that the `PUT /c/<db>/restore` endpoint consumes.

---

## Troubleshooting

| symptom | cause | fix |
|---|---|---|
| client: `SSLPeerUnverifiedException: peer not authenticated` | TLS handshake never completed — nothing is listening; the server is still booting or was stopped | wait for `[entrypoint] supervising`, check `docker compose ps` |
| client: `RuntimeException: different certificates` | the certificate changed: a wiped postgres volume, or another stack answering on the same port | restart the client and accept the new certificate; don't let two stacks share a port |
| postgres: `pg_hba.conf rejects connection ... no encryption` + flexibee: `Unexpected response (authentication method) from backend 1397113172` + client: `Chyba protokolu. Nastavení relace selhalo.` | the plaintext JDBC relay hit a TLS-only database | direct-tls: `PG_TLS_ENFORCE=pools` with md5 verifiers (fresh volume), or use the pgbouncer variant |
| pgbouncer: `no such user: <name>` / client: `password authentication failed` | `auth_query` missing or `auth_user` cannot read `pg_shadow` | keep `PGBOUNCER_AUTH_QUERY` set; `PGUSER` must be the bootstrap superuser |
| flexibee: `JDBCServer: Unexpected response (authentication method)` with pgbouncer in place | SCRAM offered to the relay | `PGBOUNCER_AUTH_TYPE=md5`, and md5 verifiers (`PG_PASSWORD_ENCRYPTION=md5`, fresh volume for `POSTGRES_HOST_AUTH_METHOD=md5`) |
| `database "centralServer" does not exist` / `relation "dbversion" does not exist` | central bootstrap did not run | check the entrypoint log; the role in `PGUSER` needs `CREATEDB` |
| direct-tls: `no encryption` during startup or `only N/M FlexiBee database connections are encrypted` | the server's JDBC connections did not negotiate TLS | rebuild with the server JDBC adapter, keep `REQUIRE_TLS=1` and check that PostgreSQL has SSL enabled |
| container takes 90 s to stop, restore left half-finished | old image without `procps` / the direct-signal shutdown | rebuild the image |
| second stack fails to bind port 5434 | both variants publish the same port | set a different `FLEXIBEE_PORT` |
| postgres: `initdb: could not find suitable text search configuration for locale "cs_CZ.utf8"` | cosmetic; PostgreSQL has no Czech FTS config and falls back to `simple` | ignore |

Useful checks:

```bash
# Are FlexiBee's own connections encrypted?
docker exec flexibee-postgres-1 psql -U dba -d postgres -tAc \
  "select count(*) filter (where s.ssl) || '/' || count(*) from pg_stat_activity a
     join pg_stat_ssl s using (pid) where a.application_name like 'ABRA Flexi%'"

# What certificate is the server presenting?
echo | openssl s_client -connect 127.0.0.1:5434 2>/dev/null | openssl x509 -noout -fingerprint -sha256

# Reproduce the desktop-client relay hop (pgbouncer variant): plaintext in, TLS out
docker exec flexibee-flexibee-1 sh -c \
  'PGPASSWORD=... psql "host=127.0.0.1 port=5435 user=admin dbname=<company> sslmode=disable" \
     -tAc "select current_user, ssl from pg_stat_ssl join pg_stat_activity using (pid) where pid=pg_backend_pid()"'
```

---

## Known limitations

- **direct-tls cannot serve the desktop client with TLS enforced for everyone**
  (`PG_TLS_ENFORCE=1`). This is a FlexiBee design constraint, not a configuration
  mistake. `PG_TLS_ENFORCE=pools` makes the client work at the cost of leaving
  its own SQL hop unencrypted.
- The pgbouncer variant requires **md5 verifiers** on the database.
- The postgres container's own certificate is generated into the image layer, not
  a volume, so recreating that container regenerates it. Harmless while
  `sslmode=require` (which does not verify); mount your own certificate at
  `/etc/postgresql/tls` for `verify-full`.
- `POSTGRES_HOST_AUTH_METHOD` and the cluster locale only apply to a fresh volume.
- The relay path has been verified with a synthetic per-company user
  (plaintext client hop, `ssl=t` upstream). The full client flow — licence,
  restore, open company — has been verified up to and including a successful
  `PUT /c/<db>/restore` (HTTP 200); re-run it after any change to the auth chain.
