#!/usr/bin/env bash
# Only run inside tests/Dockerfile: these cases write to the container's /etc.
set -euo pipefail
[[ $(readlink /usr/local/bin/docker-entrypoint.sh) == /bin/echo ]] || exit 1

export PGHOST=postgres PGPORT=5432 PGUSER=dba PGPASSWORD=test-only
export PGSSLMODE=require REQUIRE_TLS=1 WAIT_FOR_DB_TIMEOUT=1
export FLEXIBEE_PORT=5436 FLEXIBEE_FORCE_HTTPS=redirect FLEXIBEE_CENTRAL_DB=centralServer
export PGBOUNCER_LISTEN_ADDR=127.0.0.1 PGBOUNCER_LISTEN_PORT=5435
export PGBOUNCER_AUTH_TYPE=md5 PGBOUNCER_AUTH_QUERY="SELECT usename, passwd FROM pg_shadow WHERE usename = \$1"
export PGBOUNCER_POOL_MODE=session PGBOUNCER_MAX_CLIENT_CONN=200
export PGBOUNCER_DEFAULT_POOL_SIZE=25 PGBOUNCER_SERVER_TLS_SSLMODE=require

reject() {
    local message=$1
    shift
    if ( "$@" ) > /tmp/rejected 2>&1; then
        echo "Expected failure: $message" >&2
        exit 1
    fi
    grep -F "$message" /tmp/rejected
}

for dir in "$@"; do
    echo "Testing $dir"
    (
        # shellcheck disable=SC1090
        source "$dir/docker-entrypoint.sh"
        PGPASSWORD='' reject 'PGPASSWORD is required' bash "$dir/docker-entrypoint.sh" run
        ready=0
        pg_isready() { [[ $ready == 1 ]]; }
        reject 'not reachable after 1s' wait_for_upstream
        ready=1
        # Record DDL for a new cluster, then simulate a restart.
        existing=0
        psql() {
            case "$*" in
                *pg_database*) if [[ $existing == 1 ]]; then echo 1; fi ;;
                *to_regclass*) if [[ $existing == 1 ]]; then echo t; fi ;;
                *'CREATE DATABASE'*|*'INSERT INTO dbversion'*) echo "$*" >> /tmp/ddl ;;
                *' -f '*) cat "${!#}" >> /tmp/ddl ;;
                *'SELECT ssl FROM'*) echo "$encrypted" ;;
                *'AND s.ssl'*) echo 2 ;;
                *'count(*)'*) echo 3 ;;
                *) return 1 ;;
            esac
        }
        encrypted=t
        wait_for_upstream
        mkdir -p /usr/share/flexibee/lib
        touch /usr/share/flexibee/lib/winstrom-sql-test.jar
        unzip() {
            case "$3" in
                *csupgrade*) printf 'csupgrade9.sql\ncsupgrade11.sql\n' ;;
                *cscreate-pg10plus.sql) echo 'SELECT 1;' ;;
                *cscreate.sql) printf 'SET default_with_oids = false;\nGRANT SELECT TO %%admin%%;\n' ;;
            esac
        }
        : > /tmp/ddl
        bootstrap_database
        bootstrap_schema
        grep -Fq 'CREATE DATABASE "centralServer" OWNER "dba"' /tmp/ddl
        grep -Fq 'GRANT SELECT TO "dba";' /tmp/ddl
        grep -Fq 'VALUES (11, true)' /tmp/ddl
        if grep -q default_with_oids /tmp/ddl; then exit 1; fi
        existing=1
        : > /tmp/ddl
        bootstrap_database
        bootstrap_schema
        [[ ! -s /tmp/ddl ]]
        render_flexibee_config
        xml=/etc/flexibee/flexibee-server.xml
        grep -Fq 'key="defaultPort">5436<' "$xml"
        [[ $(stat -c %a "$xml") == 640 ]]
        if [[ $dir == /src ]]; then
            render_pgbouncer_config
            grep -Fq 'key="host">127.0.0.1<' "$xml"
            grep -Fq 'key="port">5435<' "$xml"
            grep -Fxq "auth_query = $PGBOUNCER_AUTH_QUERY" /etc/pgbouncer/pgbouncer.ini
            [[ $(stat -c %a /etc/pgbouncer/userlist.txt) == 640 ]]
        else
            grep -Fq 'key="host">postgres<' "$xml"
            encrypted=f
            reject 'psql connected without TLS' wait_for_upstream
            reject 'only 2/3' verify_flexibee_tls
            REQUIRE_TLS=0 verify_flexibee_tls
        fi
        shutdown
    )

    TLS_DIR=$(mktemp -d)
    export PGDATA=/tmp/pgdata TLS_DIR
    mkdir -p "$PGDATA"
    hba=$PGDATA/pg_hba.conf
    policy=$dir/postgres/pg-tls-hba.sh
    ln -sf "$policy" /usr/local/bin/pg-tls-hba.sh
    printf 'local all all trust\nhost all all all md5\n' > "$hba"
    bash "$dir/postgres/initdb/10-require-ssl.sh"
    cp "$hba" /tmp/strict
    bash "$policy"
    diff /tmp/strict "$hba"
    grep -Fxq 'hostnossl all all all reject' "$hba"
    PG_TLS_ENFORCE=pools PG_TLS_STRICT_ROLE=dba bash "$policy"
    grep -Fxq 'hostnossl all dba all reject' "$hba"
    grep -Fxq 'host all all all md5' "$hba"
    PG_TLS_ENFORCE=0 bash "$policy"
    [[ $(cat "$hba") == $'local all all trust\nhost all all all md5' ]]
    PG_TLS_ENFORCE=invalid reject 'must be 1, 0 or pools' bash "$policy"
    PG_PASSWORD_ENCRYPTION=md5 bash "$dir/postgres/entrypoint-tls.sh" postgres > /tmp/args
    grep -Fxq 'postgres -c password_encryption=md5' /tmp/args
    [[ -s $TLS_DIR/server.crt && $(stat -c %a "$TLS_DIR/server.key") == 600 ]]
    cp "$TLS_DIR/server.crt" /tmp/original.crt
    bash "$dir/postgres/entrypoint-tls.sh" postgres
    diff /tmp/original.crt "$TLS_DIR/server.crt"
done
