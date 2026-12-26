# syntax=docker/dockerfile:1
# ABRA Flexi (FlexiBee) server + pgbouncer PostgreSQL proxy.
#
# FlexiBee expects its PostgreSQL cluster on localhost:5435 (see
# /etc/flexibee/flexibee-server.xml). Instead of running a database inside this
# container, pgbouncer listens on that address and proxies to an external
# PostgreSQL. Both processes are supervised by docker-entrypoint.sh.
#
# This is the variant that works with the ABRA Flexi desktop client: FlexiBee
# relays the client's database traffic itself (cz.winstrom.net.server.tcp.
# JDBCServer) over a plain socket with no TLS support, so it can only reach a
# TLS-only database through a local terminator. pgbouncer provides that, and the
# hop it makes to PostgreSQL is encrypted. Two settings are required for the
# relay, both explained where they are defined below:
#   - pgbouncer auth_query, because the relay authenticates as the per-company
#     database user FlexiBee creates, which is not in userlist.txt, and
#   - md5 verifiers on the server, because the relay implements only auth
#     methods 0 (trust) and 5 (md5) and cannot answer a SCRAM challenge.
#
# Debian 12 (bookworm) is used because FlexiBee requires Java 11, which no
# longer exists in Debian 13, and because bookworm ships PostgreSQL 15 (inside
# FlexiBee's supported 13-17 range).
#
# ---------------------------------------------------------------------------
# NOTE - the server's own HTTPS certificate lives in the DATABASE.
#
# FlexiBee generates a self-signed certificate ("CN=ABRA Flexi Server
# Self-signed Certificate") and stores it in the central database, table
# cscert. It therefore survives container rebuilds but NOT a new/emptied
# postgres volume, and it is not in /etc/flexibee.
#
# The desktop client pins whatever certificate it saw first and refuses a
# changed one (cz.winstrom.client.RemoteCertificateVerifier). So after wiping
# the postgres volume, or when a second stack answers on the same port, a
# running client fails with 'different certificates' and must be restarted;
# if the server is down at that moment you get 'peer not authenticated'
# instead, which is a dead port, not a certificate problem.
# ---------------------------------------------------------------------------

# Remote ADD rechecks the package on each build, unlike a cached RUN curl.
# Mount it only during installation so the .deb stays out of the final image.
FROM scratch AS flexibee-package
ARG FLEXIBEE_VERSION=latest
ARG FLEXIBEE_DEB_URL
# "latest" leaves PIN empty; a pin like 2026.8.5 lives under series 2026.8.
ARG PIN=${FLEXIBEE_VERSION#latest}
ARG PIN_URL=${PIN:+https://download.flexibee.eu/download/${PIN%.*}/${PIN}/flexibee_${PIN}_all.deb}
ADD --chmod=0644 ${FLEXIBEE_DEB_URL:-${PIN_URL:-https://www.flexibee.eu/download/latest/deb/}} /flexibee.deb

FROM debian:bookworm-slim

ARG DEBIAN_FRONTEND=noninteractive

# 1) Base tooling, Czech locale (FlexiBee requires cs_CZ.utf8 for its data).
#    procps: /usr/share/flexibee/bin/functions detects a running server with
#    `ps <pid>`; without it WinStrom_detectRunning() always reports "not
#    running", so `/etc/init.d/flexibee stop` and `status` silently do nothing.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        ca-certificates curl gnupg locales-all procps tini unzip \
        pgbouncer postgresql-client-15 \
        xdg-utils hicolor-icon-theme; \
    rm -rf /var/lib/apt/lists/*

ENV LANG=cs_CZ.UTF-8 \
    LC_ALL=cs_CZ.UTF-8

# 2) Eclipse Temurin JRE 11 from the Adoptium repo. The FlexiBee package
#    explicitly accepts "temurin-11-jre" as a dependency, and its findjava()
#    helper globs /usr/lib/jvm/{java,temurin}-11-*.
RUN set -eux; \
    . /etc/os-release; \
    curl -fsSL https://packages.adoptium.net/artifactory/api/gpg/key/public \
        | gpg --dearmor -o /usr/share/keyrings/adoptium.gpg; \
    echo "deb [signed-by=/usr/share/keyrings/adoptium.gpg] https://packages.adoptium.net/artifactory/deb ${VERSION_CODENAME} main" \
        > /etc/apt/sources.list.d/adoptium.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends temurin-11-jre; \
    rm -rf /var/lib/apt/lists/*

# 3) Keep the PostgreSQL *server* out of this image. The .deb hard-depends on
#    one:
#      Depends: ... postgresql-17 | postgresql-16 | postgresql-15 | ... ,
#               postgresql-contrib-17 | ... , postgresql-client-common
#    but the database belongs in the postgres container, so satisfy those two
#    dependencies with an equivs stub instead of ~250 MB of postgres, initdb and
#    (via the JIT support) LLVM. postgresql-client-15 is installed for real in
#    step 1, because the entrypoint bootstraps the central schema with psql.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends equivs; \
    mkdir -p /tmp/equivs; \
    { \
      echo 'Section: database'; \
      echo 'Priority: optional'; \
      echo 'Standards-Version: 3.9.2'; \
      echo 'Package: flexibee-postgresql-server-dummy'; \
      echo 'Version: 15'; \
      echo 'Architecture: all'; \
      echo 'Provides: postgresql-15, postgresql, postgresql-contrib-15, postgresql-contrib'; \
      echo 'Description: Satisfies ABRA Flexi dependency on a local PostgreSQL server'; \
      echo ' The database runs in a separate container, so no server is installed'; \
      echo ' here. Installing one would only waste space and invite a second,'; \
      echo ' accidentally started cluster.'; \
    } > /tmp/equivs/control; \
    ( cd /tmp/equivs && equivs-build control ); \
    dpkg -i /tmp/equivs/flexibee-postgresql-server-dummy_15_all.deb; \
    apt-get purge -y equivs; \
    apt-get autoremove -y --purge; \
    rm -rf /tmp/equivs /var/lib/apt/lists/*

# 4) FlexiBee itself.
#    DISABLE_DB=1 is honoured by both postinst and /etc/init.d/flexibee: it
#    stops the package from creating and starting a local PostgreSQL cluster,
#    which is what lets pgbouncer own port 5435 instead.
RUN --mount=from=flexibee-package,source=/flexibee.deb,target=/tmp/flexibee.deb \
    set -eux; \
    echo 'winstrom winstrom/local-network select network' | debconf-set-selections; \
    echo 'winstrom winstrom/server-client select server'  | debconf-set-selections; \
    export DISABLE_DB=1; \
    apt-get update; \
    apt-get install -y --no-install-recommends /tmp/flexibee.deb; \
    dpkg-query -W flexibee; \
    rm -rf /var/lib/apt/lists/*; \
    # Fail the build if a server slipped back in as somebody's dependency.
    ! command -v postgres; \
    ! command -v initdb

# 5) Runtime directories. FlexiBee's start script hardcodes its FIFO and PID
#    file under /var/run, so flexibee-server runs as root (the package's own
#    default, since it references a "winstrom" user it never creates).
#    pgbouncer drops to its own unprivileged user via "user =" in its config.
RUN set -eux; \
    useradd --system --home-dir /var/lib/flexibee --create-home --shell /usr/sbin/nologin winstrom; \
    install -d -o winstrom -g winstrom /var/lib/flexibee; \
    getent group pgbouncer >/dev/null || groupadd --system pgbouncer; \
    getent passwd pgbouncer >/dev/null || \
        useradd --system --gid pgbouncer --home-dir /var/lib/pgbouncer \
                --shell /usr/sbin/nologin pgbouncer; \
    install -d -o pgbouncer -g pgbouncer /etc/pgbouncer /var/log/pgbouncer /var/run/pgbouncer; \
    touch /var/log/flexibee.log

# --- Upstream PostgreSQL (what pgbouncer proxies to) ---
ENV PGHOST=postgres \
    PGPORT=5432 \
    PGUSER=dba \
    PGPASSWORD= \
    # --- Address FlexiBee uses to reach pgbouncer (must stay 5435) ---
    PGBOUNCER_LISTEN_ADDR=127.0.0.1 \
    PGBOUNCER_LISTEN_PORT=5435 \
    # Session pooling is required: FlexiBee issues CREATE DATABASE per company,
    # which cannot run inside transaction pooling.
    PGBOUNCER_POOL_MODE=session \
    PGBOUNCER_MAX_CLIENT_CONN=200 \
    PGBOUNCER_DEFAULT_POOL_SIZE=25 \
    # Auth pgbouncer presents to FlexiBee. Must be md5 or trust: FlexiBee's
    # JDBCServer relay (used by the desktop client) hand-rolls the PostgreSQL
    # protocol and only understands auth methods 0 (trust) and 5 (md5) - it has
    # no SASL/SCRAM support, so scram-sha-256 breaks it with
    # 'Unexpected response (authentication method) from backend'.
    # This only covers the loopback hop inside this container; the hop to
    # PostgreSQL still uses scram-sha-256 over TLS.
    PGBOUNCER_AUTH_TYPE=md5 \
    # Lets pgbouncer authenticate the per-company database users FlexiBee
    # creates at runtime, which are not in userlist.txt. Runs as PGUSER, so it
    # needs to see pg_shadow (the bootstrap superuser does).
    PGBOUNCER_AUTH_QUERY="SELECT usename, passwd FROM pg_shadow WHERE usename = \$1" \
    # TLS for the pgbouncer -> PostgreSQL hop. "require" encrypts without
    # verifying the server certificate; use verify-full plus
    # PGBOUNCER_SERVER_TLS_CA_FILE to also authenticate the server.
    PGBOUNCER_SERVER_TLS_SSLMODE=require \
    # --- FlexiBee server ---
    # FlexiBee's metadata database; created on first start if missing.
    FLEXIBEE_CENTRAL_DB=centralServer \
    FLEXIBEE_PORT=5434 \
    FLEXIBEE_FORCE_HTTPS=redirect \
    WAIT_FOR_DB_TIMEOUT=60 \
    # Shutdown budget. The sum must stay below stop_grace_period in
    # docker-compose.yml (90s), otherwise the container is SIGKILLed while the
    # JVM is still closing transactions.
    FLEXIBEE_STOP_TIMEOUT=60 \
    PGBOUNCER_STOP_TIMEOUT=15

COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# 5434 is FlexiBee's actual HTTP(S) port (defaultPort), not 8080.
EXPOSE 5434

HEALTHCHECK --interval=30s --timeout=10s --start-period=240s --retries=3 \
    CMD pg_isready -h "${PGBOUNCER_LISTEN_ADDR}" -p "${PGBOUNCER_LISTEN_PORT}" >/dev/null 2>&1 \
        && test -s /var/run/flexibee.pid || exit 1

# tini reaps zombies and forwards signals to the entrypoint.
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/docker-entrypoint.sh"]
CMD ["run"]
