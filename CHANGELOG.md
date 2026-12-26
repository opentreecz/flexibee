# Changelog

Notable changes to these Compose stacks, newest first. Rationale and the measured
evidence are kept here on purpose: most of these fixes look arbitrary until you
know which FlexiBee behaviour forced them. See `README.md` for how to use the
result.

## Unreleased

### Added

- GitHub Actions tests both stacks on pull requests and publishes tested
  images to GHCR on `main`, weekly and on manual runs. Each GitHub Release
  includes a versioned Git tag, pinned Compose files, CI/CD results and shell
  coverage reports. Dependabot checks Actions and Docker images weekly.

- **`PG_TLS_ENFORCE=pools` (direct-tls)** — a third TLS mode that lets the
  desktop client work without dropping TLS for everything. FlexiBee's own pools
  authenticate as `PGUSER`, the JDBC relay always authenticates as a per-company
  user, so `pg_hba.conf` can require TLS for the former and exempt the latter:

  ```
  hostssl   all all all md5     # everything, over TLS
  hostnossl all dba all reject  # PGUSER must never degrade to plaintext
  host      all all all md5     # per-company users: the relay's hop
  ```

  Verified from inside the flexibee container:

  | connection | result |
  |---|---|
  | `dba`, plaintext | `FATAL: pg_hba.conf rejects connection … no encryption` |
  | `dba`, TLS | `dba\|t` |
  | company user, plaintext | `relprobe\|f` (the relay hop) |
  | company user, TLS | `relprobe\|t` |
  | wrong password | `FATAL: password authentication failed` |

  Requires md5 verifiers (`PG_PASSWORD_ENCRYPTION=md5`, and
  `POSTGRES_HOST_AUTH_METHOD=md5` on a fresh volume) because the relay implements
  only auth methods 0 and 5. New knobs: `PG_TLS_STRICT_ROLE`,
  `PG_TLS_PLAINTEXT_METHOD`. Invalid mode values now fail the start loudly.

- **pgbouncer `auth_query`** — the pgbouncer variant could not serve the desktop
  client either: `userlist.txt` only holds `PGUSER`, but the relay authenticates
  as the per-company user FlexiBee creates at runtime, so opening a company died
  with `no such user: <name>` / `password authentication failed`. pgbouncer now
  resolves unknown users against the upstream via
  `auth_user`/`PGBOUNCER_AUTH_QUERY`, and the database uses md5 verifiers
  (`POSTGRES_HOST_AUTH_METHOD`, new `PG_PASSWORD_ENCRYPTION`) because pgbouncer
  cannot answer an md5 client challenge from a SCRAM verifier. Verified:
  per-company user authenticates through pgbouncer with `ssl=t` on the upstream
  hop; wrong passwords still rejected.

- **`FLEXIBEE_PORT`** — sets the container *and* published port to the same
  number, because FlexiBee hands clients a JDBC URL containing its own
  `defaultPort` and a host-side remap would break the relay. Makes it possible to
  run both stacks at once.

- **`FLEXIBEE_STOP_TIMEOUT` / `PGBOUNCER_STOP_TIMEOUT`** — explicit shutdown
  budgets, kept below `stop_grace_period`.

- `README.md`, `direct-tls/README.md`, this changelog.

### Fixed

- **Direct TLS on FlexiBee 2026.8.5.** The server requested `sslmode=disable`
  even with the current JDBC driver. The server-only adapter requires TLS by
  default, and the build keeps newer bundled drivers instead of downgrading
  them. The smoke test checks live PostgreSQL sessions for encryption.

- **Graceful shutdown never worked.** `/etc/init.d/flexibee stop` only kills the
  JVM if `WinStrom_detectRunning()` confirms it is alive, and that helper shells
  out to `ps <pid>` — absent from Debian slim images. The stop was therefore a
  silent no-op that merely deleted the pidfile; the entrypoint's wait loop, which
  watched the *pidfile*, then returned immediately and the JVM was SIGKILLed by
  the runtime. Any `docker compose stop/down/restart` during a company restore
  left a half-created database and `unexpected EOF on client connection with an
  open transaction` in the postgres log.

  Fixes: install `procps`; signal the JVM directly with `SIGTERM`; watch the pid,
  not the pidfile; log progress every 15 s; escalate to `SIGKILL` only after the
  timeout, with a warning. Measured before: 79.6 s and a SIGKILL on an idle
  server. After: 5 s, exit 0, no postgres complaints. A real 41.7 s company
  restore then completed (`PUT /c/<db>/restore … => 200`).

- **PostgreSQL server no longer installed in the flexibee image.** The `.deb`
  hard-depends on one (`postgresql-17 | … | postgresql-13`,
  `postgresql-contrib-*`), which dragged in `postgres`, `initdb`, `pg_ctl`,
  contrib and — via postgres's JIT — LLVM: ~250 MB of a database engine in the
  container that must not host one, previously "handled" by running
  `pg_dropcluster` afterwards. Now satisfied by an **equivs stub** that
  `Provides: postgresql-15, postgresql, postgresql-contrib-15,
  postgresql-contrib`; only `postgresql-client-15` is installed for real, for the
  entrypoint's `psql` bootstrap. The build fails if a server reappears
  (`! command -v postgres; ! command -v initdb`).

  Verified with `--no-cache`: apt configures only `postgresql-client-common`,
  `postgresql-client-15` and the stub; no `postgres`, `postmaster`, `initdb`,
  `pg_ctl`, `pg_createcluster`, `pg_dropcluster` in the image; `dpkg -C` clean;
  1.07 GB → 819 MB.

- **`PG_TLS_ENFORCE` was a one-shot setting.** The `pg_hba.conf` rewrite only ran
  from `/docker-entrypoint-initdb.d`, i.e. once at cluster creation, so changing
  the value appeared to do nothing and invited a needless `down -v`. The logic
  moved to a shared, idempotent `postgres/pg-tls-hba.sh`, applied on every start
  (the initdb hook now just calls it). Managed-block markers prevent duplicate
  rules. Verified: toggling the mode across a restart changes the rules, plaintext
  and TLS behave accordingly, and existing data survives.

- **Both stacks now default to `FLEXIBEE_VERSION=latest`.** BuildKit checks
  ABRA's Debian server download on each build, so a cached install no longer
  hides new releases. Set `FLEXIBEE_VERSION` to a specific release to match a
  desktop client, or use `FLEXIBEE_DEB_URL` to override the package URL.

### Documented

- **The server's HTTPS certificate lives in the database**, as a JKS keystore in
  `centralServer.cscert` (alias `winstrom`, `feedfeed` magic bytes) — not in
  `/etc/flexibee`. It survives image rebuilds but not a wiped postgres volume,
  and the desktop client pins it, hence `different certificates` after a wipe or
  when a second stack answers on the same port. `peer not authenticated` is the
  other one: a dead port, not a certificate problem.

- **The JDBC relay is the root of the TLS awkwardness.** FlexiBee reaches the
  database over two paths: its own pgjdbc pools, and
  `cz.winstrom.net.server.tcp.JDBCServer`, which relays the desktop client's wire
  protocol over a plain socket with no TLS and no SCRAM support. Against a
  TLS-only database it fails and FlexiBee misreads postgres's `ErrorResponse` as
  an auth-method integer: `Unexpected response (authentication method) from
  backend 1397113172` — `0x53464154`, ASCII `SFAT`, i.e. the `S` field code plus
  `FATAL`.

- Troubleshooting table mapping the exact log lines to cause and fix; why the
  central schema is bootstrapped by the entrypoint; why pgjdbc is upgraded in
  direct-tls; ports; image defaults.

### Removed

- Stray empty `direct-tls/200` file.
- `pg_dropcluster` build step (nothing to drop any more).
