#!/usr/bin/env bash
set -euo pipefail

# Every invocation owns a separate network and empty volumes.
compose=(docker compose --env-file /dev/null -p "flexibee-test-$$-$RANDOM" -f "$1")
PGPASSWORD=$(openssl rand -hex 24)
export PGPASSWORD PGUSER=dba FLEXIBEE_BIND=127.0.0.1 FLEXIBEE_PORT=$((20000 + RANDOM))
cleanup() {
    if (( $? != 0 )); then
        "${compose[@]}" logs --tail=50 || true
        "${compose[@]}" exec -T flexibee tail -n 50 /var/log/flexibee.log || true
    fi
    "${compose[@]}" down --volumes
}
trap cleanup EXIT

"${compose[@]}" up --no-build --pull never --wait --wait-timeout 240
app=$("${compose[@]}" ps -q flexibee)
[[ $(docker exec "$app" dpkg-query -W -f='${Version}' flexibee) == "$2" ]]
docker exec "$app" test ! -e /tmp/flexibee.deb

# The JVM may have a PID well before the self-signed HTTPS endpoint is ready.
status=$(curl -ksS --retry 30 --retry-delay 2 --retry-all-errors --retry-max-time 120 \
    --max-time 10 -o /dev/null -w '%{http_code}' "https://127.0.0.1:$FLEXIBEE_PORT/")
echo "FlexiBee $2: HTTPS $status"
[[ $status =~ ^(2..|3..|401|403)$ ]]

psql=("${compose[@]}" exec -T postgres psql -U dba -d centralServer -v ON_ERROR_STOP=1 -Atc)
[[ $("${psql[@]}" 'SELECT dbversion > 0 FROM dbversion LIMIT 1') == t ]]
[[ $("${psql[@]}" "SELECT count(*) > 0 AND bool_and(s.ssl)
    FROM pg_stat_activity a JOIN pg_stat_ssl s USING (pid)
    WHERE a.datname = 'centralServer' AND a.client_addr IS NOT NULL") == t ]]
echo "Central schema and encrypted database sessions verified"
"${compose[@]}" stop flexibee
[[ $(docker inspect -f '{{.State.ExitCode}}:{{.RestartCount}}' "$app") == 0:0 ]]
echo "Clean shutdown verified"
