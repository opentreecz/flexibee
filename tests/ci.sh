#!/usr/bin/env bash
# Run from the repository root. No registry login or local .env required.
set -euo pipefail

scripts=(docker-entrypoint.sh direct-tls/docker-entrypoint.sh {,direct-tls/}postgres/{,initdb/}*.sh tests/*.sh .github/scripts/*.sh)
for file in "${scripts[@]}"; do bash -n "$file"; done
shellcheck "${scripts[@]}"

mkdir -p dist/reports
docker build --no-cache -f tests/Dockerfile --output type=local,dest=dist/reports .
jq -s '{
    files: [.[].files[]], covered_lines: (map(.covered_lines) | add),
    total_lines: (map(.total_lines) | add)
} | .percent = ((1000 * .covered_lines / .total_lines | round) / 10)' \
    dist/reports/{pgbouncer,direct-tls}.json > dist/coverage.json
jq -r '"Shell unit coverage: \(.percent)% (\(.covered_lines)/\(.total_lines) lines)"' dist/coverage.json
jq -e '(.files | length) == 8 and .percent >= 60' dist/coverage.json >/dev/null
jq '{schemaVersion: 1, label: "shell coverage", message: "\(.percent)%",
    color: (if .percent >= 80 then "brightgreen" else "yellowgreen" end)}' \
    dist/coverage.json > dist/coverage-badge.json

repo=ghcr.io/opentreecz/flexibee
labels=(--label org.opencontainers.image.source=https://github.com/opentreecz/flexibee
        --label "org.opencontainers.image.revision=${GITHUB_SHA:-$(git rev-parse HEAD)}")
version=
: > dist/images.txt
for dir in . direct-tls; do
    suffix=
    if [[ $dir == direct-tls ]]; then suffix=-direct-tls; fi
    docker compose --env-file "$dir/.env.example" -f "$dir/docker-compose.yml" config -q
    docker build "${labels[@]}" --iidfile dist/app.id "$dir"
    id=$(cat dist/app.id)
    installed=$(docker run --rm --network none "$id" dpkg-query -W -f='${Version}' flexibee)
    version=${version:-$installed}
    if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || $installed != "$version" ]]; then
        echo "Invalid or inconsistent FlexiBee version: $version / $installed" >&2
        exit 1
    fi
    tag=v${version}-r${GITHUB_RUN_NUMBER:-0}
    app=$repo:$tag$suffix
    docker tag "$id" "$app"
    docker build "${labels[@]}" --tag "$app-postgres" "$dir/postgres"
    printf '%s\n' "$app" "$app-postgres" >> dist/images.txt

    # Keep runtime variables literal, remove build contexts, and test the
    # exact Compose files and images that users will get from the release.
    compose=dist/compose$suffix.yml
    docker compose --env-file /dev/null -f "$dir/docker-compose.yml" config \
        --no-interpolate --no-normalize --format json |
        jq --arg app "$app" 'del(.name, .services[].build) |
            .services.flexibee.image = $app | .services.postgres.image = ($app + "-postgres")' |
        docker compose -p flexibee --env-file /dev/null -f - config \
            --no-interpolate --no-normalize > "$compose"
    bash tests/smoke.sh "$compose" "$version"
done
echo "$tag" > dist/tag
