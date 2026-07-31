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

```bash
cp .env.example .env          # then edit PGPASSWORD
docker compose up -d
docker compose logs -f flexibee
```

Expect:

```
[entrypoint] postgres reachable, psql connection is TLS-encrypted
[entrypoint] central schema initialised at version 31
[entrypoint] TLS confirmed: 3/3 FlexiBee database connections encrypted
[entrypoint] supervising flexibee=<pid>
```

## Specifics of this variant

- **pgjdbc is upgraded** to `PGJDBC_VERSION` (42.7.4, sha256-pinned). FlexiBee
  bundles 42.2.4, which never requests TLS, so a TLS-only server rejects it with
  `no encryption`. FlexiBee builds its JDBC URL itself and exposes no
  `ssl`/`sslmode` setting, so upgrading the driver is the only way to encrypt the
  link without inserting a proxy. Set `PGJDBC_VERSION=` (empty) to keep the
  original driver — then the link is plaintext and `REQUIRE_TLS` must be `0`.
- **`REQUIRE_TLS=1`** makes the entrypoint refuse to run unless every FlexiBee
  database connection it can see is encrypted, instead of quietly degrading.
- **`PG_TLS_ENFORCE`** rewrites `pg_hba.conf` (`host` → `hostssl` plus an
  explicit `hostnossl all all all reject`). It is re-applied on every start, so
  it can be toggled without recreating the volume.
- No PostgreSQL **server** is installed in the flexibee image; only
  `postgresql-client-15`, for the entrypoint's `psql` bootstrap. See the "No
  PostgreSQL server in the app image" section of `../README.md`.
