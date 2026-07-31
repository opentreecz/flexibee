#!/usr/bin/env bash
# Applies the TLS policy for TCP connections in pg_hba.conf.
#
# PG_TLS_ENFORCE=1      (default) TLS required on every TCP connection.
# PG_TLS_ENFORCE=0                plaintext TCP allowed for everyone.
# PG_TLS_ENFORCE=pools            TLS required for PG_TLS_STRICT_ROLE (FlexiBee's
#                                 own pools and the bootstrap), plaintext allowed
#                                 for every other role.
#
# The "pools" mode exists for the ABRA Flexi desktop client. FlexiBee relays the
# client's SQL itself (cz.winstrom.net.server.tcp.JDBCServer) over a plain socket
# that cannot do TLS, and that relay authenticates as the per-company database
# user FlexiBee creates - never as PG_TLS_STRICT_ROLE. Splitting the rules by
# role therefore keeps FlexiBee's own traffic (REST API, restores, upgrades)
# encrypted and unable to fall back silently, while letting the relay connect.
# The client's own SQL is then unencrypted on the container network; use the
# pgbouncer variant if that is not acceptable.
#
# Because the relay implements only auth methods 0 (trust) and 5 (md5), the
# plaintext rule uses md5, which requires md5 verifiers
# (PG_PASSWORD_ENCRYPTION=md5, and POSTGRES_HOST_AUTH_METHOD=md5 on a fresh
# volume). A SCRAM verifier cannot answer an md5 challenge.
#
# Local socket rules are never touched, so the image's own bootstrap and the
# healthcheck keep working.
#
# This is idempotent and runs on every container start, so changing the mode
# takes effect after a restart - no need to recreate the volume. It is also
# called from /docker-entrypoint-initdb.d for the very first start, where
# pg_hba.conf does not exist yet when the entrypoint runs.
set -euo pipefail

HBA="${PGDATA:-/var/lib/postgresql/data}/pg_hba.conf"
MARK_BEGIN='# BEGIN managed by pg-tls-hba.sh - do not edit'
MARK_END='# END managed by pg-tls-hba.sh'
MODE="${PG_TLS_ENFORCE:-1}"
STRICT_ROLE="${PG_TLS_STRICT_ROLE:-${POSTGRES_USER:-postgres}}"
PLAINTEXT_METHOD="${PG_TLS_PLAINTEXT_METHOD:-md5}"

# Nothing to do before initdb has created the cluster.
[ -s "$HBA" ] || exit 0

# Drop any block we added earlier so repeated runs cannot stack up.
sed -i "\%^${MARK_BEGIN}\$%,\%^${MARK_END}\$%d" "$HBA"

# "hostssl"/"hostnossl" start with "host" too, but are followed by more letters
# rather than whitespace, so these conversions leave them alone.
require_tls_on_generated_rules() { sed -i -E 's/^host([[:space:]]+)/hostssl\1/' "$HBA"; }
allow_plaintext_on_generated_rules() { sed -i -E 's/^hostssl([[:space:]]+)/host\1/' "$HBA"; }

case "$MODE" in
    1)
        require_tls_on_generated_rules
        cat >> "$HBA" <<EOF
${MARK_BEGIN}
# Reject any non-TLS TCP attempt explicitly, so a client that silently falls
# back to plaintext fails loudly instead of connecting unencrypted.
hostnossl all all all reject
${MARK_END}
EOF
        echo "[postgres-tls] pg_hba.conf: TLS required for all TCP connections"
        ;;
    0)
        allow_plaintext_on_generated_rules
        echo "[postgres-tls] pg_hba.conf: plaintext TCP allowed (PG_TLS_ENFORCE=0)"
        ;;
    pools)
        require_tls_on_generated_rules
        # First match wins, so order matters:
        #   role plaintext -> rejected by the hostnossl rule
        #   role over TLS  -> already matched by the hostssl rules above
        #   others plaintext -> falls through to the host rule
        cat >> "$HBA" <<EOF
${MARK_BEGIN}
# TLS is mandatory for '${STRICT_ROLE}', which is what FlexiBee's own connection
# pools and the schema bootstrap use: they must never degrade to plaintext.
hostnossl all ${STRICT_ROLE} all reject
# Everything else is the desktop client's SQL, relayed by FlexiBee over a socket
# that cannot negotiate TLS. Allowed in plaintext, md5 only - the relay
# understands no other auth method.
host all all all ${PLAINTEXT_METHOD}
${MARK_END}
EOF
        echo "[postgres-tls] pg_hba.conf: TLS required for '${STRICT_ROLE}', plaintext allowed for other roles (PG_TLS_ENFORCE=pools)"
        ;;
    *)
        echo "[postgres-tls] ERROR: PG_TLS_ENFORCE must be 1, 0 or pools (got '${MODE}')" >&2
        exit 1
        ;;
esac

# sed -i replaces the file, so restore ownership and mode for the server.
chown postgres:postgres "$HBA" 2>/dev/null || true
chmod 600 "$HBA"
