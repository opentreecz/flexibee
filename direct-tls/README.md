# direct-tls variant

ABRA Flexi Server talking **straight** to PostgreSQL over TLS — no connection
proxy of any kind. Full documentation for both variants is in
[`../README.md`](../README.md); this file only covers what is specific here.

## Read this before you use it

FlexiBee relays the desktop client's database traffic itself
(`cz.winstrom.net.server.tcp.JDBCServer`) over a plain socket with no TLS support
and no SCRAM support. With `PG_TLS_ENFORCE=1` a TLS-only PostgreSQL therefore
rejects it: the company *restores* fine and then fails when it is opened.

```
postgres: FATAL: pg_hba.conf rejects connection for host "...", user "admin", ... no encryption
flexibee: ERROR JDBCServer - Unexpected response (authentication method) from backend 1397113172
client:   PSQLException: Chyba protokolu. Nastavení relace selhalo.
```

Pick a mode:

| you use | set | result |
|---|---|---|
| REST API only | `PG_TLS_ENFORCE=1` (default) | everything encrypted and enforced |
| desktop client | `PG_TLS_ENFORCE=pools` + `POSTGRES_HOST_AUTH_METHOD=md5` + `PG_PASSWORD_ENCRYPTION=md5` | FlexiBee's own pools still TLS-only; the client's relayed SQL goes in plaintext between the containers |
| don't care | `PG_TLS_ENFORCE=0` + `REQUIRE_TLS=0` | nothing enforced |

`pools` works because FlexiBee's own connection pools authenticate as `PGUSER`
while the relay always authenticates as a per-company user, so `pg_hba.conf` can
require TLS for the former and exempt the latter:

```
hostssl   all all all md5     # everything, over TLS
hostnossl all dba all reject  # PGUSER must never degrade to plaintext
host      all all all md5     # per-company users: the relay's hop
```

If you need the client's SQL encrypted too, use the **pgbouncer variant** one
directory up: it terminates TLS on container loopback and encrypts every
FlexiBee code path, relay included.

`PG_TLS_ENFORCE` is re-applied on every start, so switching modes is just
`docker compose up -d`. `POSTGRES_HOST_AUTH_METHOD` is not — it is an initdb-time
setting, so going to or from `md5` needs a fresh postgres volume.

## Quick start

To run a tested release without building, start in a new directory:

```bash
curl -fL https://github.com/opentreecz/flexibee/releases/latest/download/compose-direct-tls.yml -o compose.yml
umask 077
printf 'PGPASSWORD=%s\n' "$(openssl rand -hex 32)" > .env
docker compose up -d
docker compose logs -f flexibee
```

To build the latest ABRA release locally from `direct-tls/`:

```bash
cp .env.example .env          # then edit PGPASSWORD
docker compose up -d --build
docker compose logs -f flexibee
```

Expect:

```
[entrypoint] postgres reachable, psql connection is TLS-encrypted
[entrypoint] central schema initialised at version 33
[entrypoint] TLS confirmed: 3/3 FlexiBee database connections encrypted
[entrypoint] supervising flexibee=<pid>
```

## Specifics of this variant

- **`REQUIRE_TLS=1`** registers a [server-side JDBC adapter](RequireTlsDriver.java).
  FlexiBee 2026.8.5 explicitly sets `sslmode=disable` in its JDBC URLs, overriding
  the driver's defaults. The adapter requests `sslmode=require` and preserves
  stronger URL settings. The entrypoint checks the resulting database sessions.
  `REQUIRE_TLS=0` leaves the original driver in control. This setting does not
  change the desktop client's separate relay.
- **`PGJDBC_VERSION`** is a minimum for legacy packages. The build upgrades
  older drivers to the checksum-pinned 42.7.4 and keeps newer drivers such as
  42.7.12 in FlexiBee 2026.8.5. Set `PGJDBC_VERSION=` to skip the upgrade.
- **`PG_TLS_ENFORCE`** rewrites `pg_hba.conf` (`host` → `hostssl` plus an
  explicit `hostnossl all all all reject`). It is re-applied on every start, so
  it can be toggled without recreating the volume.
- No PostgreSQL **server** is installed in the flexibee image; only
  `postgresql-client-15`, for the entrypoint's `psql` bootstrap. See the "No
  PostgreSQL server in the app image" section of `../README.md`.
