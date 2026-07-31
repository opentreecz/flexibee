#!/usr/bin/env bash
# Generates a self-signed server certificate (unless one is mounted) and then
# hands over to the stock postgres entrypoint.
set -euo pipefail

TLS_DIR=${TLS_DIR:-/etc/postgresql/tls}
CRT="$TLS_DIR/server.crt"
KEY="$TLS_DIR/server.key"

if [ ! -s "$CRT" ] || [ ! -s "$KEY" ]; then
    echo "[postgres-tls] generating self-signed certificate for CN=${TLS_CN:-postgres}"
    mkdir -p "$TLS_DIR"
    openssl req -new -x509 -nodes -newkey rsa:2048 -days "${TLS_DAYS:-3650}" \
        -subj "/CN=${TLS_CN:-postgres}" \
        -addext "subjectAltName=DNS:${TLS_CN:-postgres},DNS:localhost,IP:127.0.0.1" \
        -keyout "$KEY" -out "$CRT" >/dev/null 2>&1
fi

# PostgreSQL refuses to start if the key is group/world readable.
chown postgres:postgres "$CRT" "$KEY"
chmod 600 "$KEY"
chmod 644 "$CRT"

# Re-apply the pg_hba policy on every start, so PG_TLS_ENFORCE can be toggled
# without recreating the data volume. On a brand-new volume this is a no-op and
# the initdb hook does the work instead.
/usr/local/bin/pg-tls-hba.sh

# Verifier format for passwords set from now on. Leave unset for the PostgreSQL
# default (scram-sha-256). The pgbouncer variant needs md5, because FlexiBee's
# JDBCServer relay only understands auth methods 0 (trust) and 5 (md5), and a
# SCRAM verifier cannot answer an md5 challenge - so the per-company users
# FlexiBee creates would be unusable by the desktop client. The wire itself is
# still TLS-encrypted in both cases.
if [ -n "${PG_PASSWORD_ENCRYPTION:-}" ]; then
    echo "[postgres-tls] password_encryption=${PG_PASSWORD_ENCRYPTION}"
    set -- "$@" -c "password_encryption=${PG_PASSWORD_ENCRYPTION}"
fi

exec docker-entrypoint.sh "$@"
