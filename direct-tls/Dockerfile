# syntax=docker/dockerfile:1
# ABRA Flexi (FlexiBee) server, connecting directly to an external PostgreSQL
# over TLS. No connection proxy of any kind is installed.
#
# ---------------------------------------------------------------------------
# IMPORTANT - TLS covers the REST/API paths only, NOT the desktop client.
#
# FlexiBee reaches the database over two different code paths:
#   1. Its own connection pools (REST API, Hibernate) use pgjdbc. The JDBC
#      adapter below requires TLS on these connections by default.
#   2. The ABRA Flexi *desktop client* is handed a JDBC URL pointing back at
#      FlexiBee's own port 5434. FlexiBee then relays the PostgreSQL wire
#      protocol to the database itself, in cz.winstrom.net.server.tcp.JDBCServer,
#      using a plain java.net.Socket. That relay contains no SSL code at all
#      and offers no setting, so it CANNOT connect to a TLS-only database. It
#      fails with 'pg_hba.conf rejects connection ... no encryption' and
#      'JDBCServer: Unexpected response (authentication method) from backend'.
#
# So if you use the desktop client, either:
#   - set PG_TLS_ENFORCE=0 on the postgres service to allow plaintext TCP
#     (traffic between the containers is then unencrypted), or
#   - use the pgbouncer variant in the parent directory, which terminates TLS
#     locally and therefore encrypts BOTH paths, relay included. Recommended.
# ---------------------------------------------------------------------------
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
# the postgres volume, or when this stack and the pgbouncer one take turns on
# the same port, a running client fails with 'different certificates' and must
# be restarted; if the server is down at that moment you get 'peer not
# authenticated' instead, which is a dead port, not a certificate problem.
# ---------------------------------------------------------------------------
#
# Contents: the FlexiBee .deb, a Temurin 11 JRE, and the few OS packages the
# .deb's own postinst needs. NO PostgreSQL server is installed - the database
# runs in its own container. Only postgresql-client-15 is present, for the psql
# calls the entrypoint makes while bootstrapping the central schema.
#
# Debian 12 (bookworm) is required: FlexiBee needs Java 11, which Debian 13 no
# longer ships, and bookworm's PostgreSQL 15 is inside FlexiBee's 13-17 range.

# Remote ADD rechecks the package on each build, unlike a cached RUN curl.
# Mount it only during installation so the .deb stays out of the final image.
FROM scratch AS flexibee-package
ARG FLEXIBEE_VERSION=latest
ARG FLEXIBEE_DEB_URL
# "latest" leaves PIN empty; a pin like 2026.8.5 lives under series 2026.8.
ARG PIN=${FLEXIBEE_VERSION#latest}
ARG PIN_URL=${PIN:+https://download.flexibee.eu/download/${PIN%.*}/${PIN}/flexibee_${PIN}_all.deb}
ADD --chmod=0644 ${FLEXIBEE_DEB_URL:-${PIN_URL:-https://www.flexibee.eu/download/latest/deb/}} /flexibee.deb

FROM debian:bookworm-slim AS server

ARG DEBIAN_FRONTEND=noninteractive

# Minimum pgjdbc for older FlexiBee releases. Keep newer bundled drivers.
ARG PGJDBC_VERSION=42.7.4
ARG PGJDBC_SHA256=188976721ead8e8627eb6d8389d500dccc0c9bebd885268a3047180274a6031e

# 1) Base tooling. locales-all: FlexiBee needs cs_CZ.utf8. xdg-utils and
#    hicolor-icon-theme: the .deb's postinst calls xdg-icon-resource and fails
#    without a writable icon theme dir. unzip: reads the bundled schema SQL.
#    procps: /usr/share/flexibee/bin/functions detects a running server with
#    `ps <pid>`; without it WinStrom_detectRunning() always reports "not
#    running", so `/etc/init.d/flexibee stop` and `status` silently do nothing.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        ca-certificates curl gnupg locales-all procps tini unzip \
        xdg-utils hicolor-icon-theme; \
    rm -rf /var/lib/apt/lists/*

ENV LANG=cs_CZ.UTF-8 \
    LC_ALL=cs_CZ.UTF-8

# 2) Eclipse Temurin JRE 11. The FlexiBee package accepts "temurin-11-jre" as a
#    dependency, and its findjava() helper globs /usr/lib/jvm/{java,temurin}-11-*.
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
#    dependencies with an equivs stub package instead of ~44 MB of postgres,
#    initdb and friends. Only the client is installed for real, because the
#    entrypoint uses psql to create and populate the central database.
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends equivs postgresql-client-15; \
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

# 4) FlexiBee itself. DISABLE_DB=1 is honoured by the postinst and by
#    /etc/init.d/flexibee: it skips creating and starting a local cluster,
#    since the database is external.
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

# 5) Upgrade legacy pgjdbc only (see ARG above).
#    FlexiBee builds its server classpath from lib/server.txt, so that list is
#    updated alongside the jar.
RUN set -eux; \
    set -- /usr/share/flexibee/lib/postgresql-*.jar; \
    test "$#" -eq 1; test -f "$1"; \
    old="$1"; bundled="${old##*/postgresql-}"; \
    if [ -n "${PGJDBC_VERSION}" ] && dpkg --compare-versions "${bundled%.jar}" lt "$PGJDBC_VERSION"; then \
        new="/usr/share/flexibee/lib/postgresql-${PGJDBC_VERSION}.jar"; \
        curl -fsSL -o "$new" \
            "https://repo1.maven.org/maven2/org/postgresql/postgresql/${PGJDBC_VERSION}/postgresql-${PGJDBC_VERSION}.jar"; \
        echo "${PGJDBC_SHA256}  ${new}" | sha256sum -c -; \
        sed -i "s|^$(basename "$old")$|$(basename "$new")|" /usr/share/flexibee/lib/server.txt; \
        rm -f "$old"; \
        grep -qx "$(basename "$new")" /usr/share/flexibee/lib/server.txt; \
    fi

# The server supplies sslmode=disable even with modern pgjdbc. Use the JDBC
# service provider interface without changing ABRA's jars or client classpath.
FROM eclipse-temurin:25-jdk AS jdbc
WORKDIR /build
COPY --from=server /usr/share/flexibee/lib/postgresql-*.jar ./
COPY RequireTlsDriver.java .
RUN set -eux; \
    mkdir -p classes/META-INF/services; \
    javac -cp '*' -d classes RequireTlsDriver.java; \
    echo cz.opentree.flexibee.RequireTlsDriver > classes/META-INF/services/java.sql.Driver; \
    jar cf require-tls.jar -C classes .

FROM server
COPY --from=jdbc /build/require-tls.jar /usr/share/flexibee/lib/
RUN sed -i '/^postgresql-.*\.jar$/i require-tls.jar' /usr/share/flexibee/lib/server.txt && \
    grep -Fxq require-tls.jar /usr/share/flexibee/lib/server.txt

# 6) FlexiBee's start script hardcodes its FIFO and PID file under /var/run, so
#    the server runs as root - the package's own default, since it refers to a
#    "winstrom" user it never actually creates.
RUN set -eux; \
    useradd --system --home-dir /var/lib/flexibee --create-home --shell /usr/sbin/nologin winstrom; \
    install -d -o winstrom -g winstrom /var/lib/flexibee; \
    touch /var/log/flexibee.log

# --- External PostgreSQL ---
ENV PGHOST=postgres \
    PGPORT=5432 \
    PGUSER=dba \
    PGPASSWORD= \
    # Applies to psql (wait + bootstrap). FlexiBee's JDBC driver negotiates TLS
    # on its own; REQUIRE_TLS below asserts that it actually did.
    PGSSLMODE=require \
    REQUIRE_TLS=1 \
    # FlexiBee's metadata database; created on first start if missing.
    FLEXIBEE_CENTRAL_DB=centralServer \
    # --- FlexiBee server ---
    FLEXIBEE_PORT=5434 \
    FLEXIBEE_FORCE_HTTPS=redirect \
    WAIT_FOR_DB_TIMEOUT=60 \
    # Seconds granted to the JVM on shutdown. Must stay below
    # stop_grace_period in docker-compose.yml (90s), otherwise the container is
    # SIGKILLed while the server is still closing transactions - which can
    # leave a half-restored company database behind.
    FLEXIBEE_STOP_TIMEOUT=75

COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# 5434 is FlexiBee's actual HTTP(S) port (defaultPort), not 8080.
EXPOSE 5434

HEALTHCHECK --interval=30s --timeout=10s --start-period=240s --retries=3 \
    CMD test -s /var/run/flexibee.pid \
        && kill -0 "$(cat /var/run/flexibee.pid)" 2>/dev/null || exit 1

# tini reaps zombies and forwards signals to the entrypoint.
ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/docker-entrypoint.sh"]
CMD ["run"]
