#!/usr/bin/env bash
# First start only: pg_hba.conf does not exist yet when entrypoint-tls.sh runs,
# so apply the TLS policy here, once initdb has created the cluster. Every later
# start is handled by entrypoint-tls.sh. See pg-tls-hba.sh for the details.
set -euo pipefail
exec /usr/local/bin/pg-tls-hba.sh
