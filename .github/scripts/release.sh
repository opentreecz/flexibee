#!/usr/bin/env bash
# Only the protected publish job has write permissions.
set -euo pipefail
[[ $GITHUB_REF == refs/heads/main && $GITHUB_REPOSITORY == opentreecz/flexibee ]]
tag=$(<dist/tag)
[[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+-r[0-9]+$ ]]
if [[ $(gh api "repos/$GITHUB_REPOSITORY/commits/main" --jq .sha) != "$GITHUB_SHA" ]]; then
    echo "main has advanced; refusing to replace latest with an older commit." >&2
    exit 1
fi
if gh release view "$tag" >/dev/null 2>&1; then
    echo "Release $tag already exists."
    exit 0
fi

repo=ghcr.io/opentreecz/flexibee
docker load -i dist/images.tar.gz
echo "$GH_TOKEN" | docker login ghcr.io -u "$GITHUB_ACTOR" --password-stdin
trap 'docker logout ghcr.io' EXIT
mapfile -t images < dist/images.txt
[[ ${#images[@]} == 4 ]]
for image in "${images[@]}"; do
    [[ $image == "$repo:$tag"* ]]
    tested=$(docker image inspect -f '{{.Id}}' "$image")
    docker push "$image"
    docker pull --quiet "$image"
    [[ $(docker image inspect -f '{{.Id}}' "$image") == "$tested" ]]
done

# Promote only after every versioned image passes the registry round trip.
for image in "${images[@]}"; do
    latest=${image/:$tag/:latest}
    docker tag "$image" "$latest"
    docker push "$latest"
done

coverage=$(jq -r .percent dist/coverage.json)
cat > dist/notes.md <<EOF
**CI passed** — ShellCheck, shell unit tests, both Docker builds, HTTPS,
schema bootstrap, database TLS and graceful shutdown. **Shell line coverage: ${coverage}%.**

**CD passed** — All four tested images were pushed to GHCR and pulled back
with matching image IDs. Rolling tags were updated.

[Workflow run]($GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID) · Commit \`$GITHUB_SHA\`

Download \`compose.yml\` (pgbouncer) or \`compose-direct-tls.yml\` (direct TLS)
as \`compose.yml\`, set \`PGPASSWORD\` in \`.env\`, then run \`docker compose up -d\`.
For an offline installation, first run \`docker load -i images.tar.gz\`.

~~~sh
$(sed 's/^/docker pull /' dist/images.txt)
~~~
EOF
gh release create "$tag" --target "$GITHUB_SHA" --latest --title "ABRA Flexi $tag" \
    --notes-file dist/notes.md dist/compose*.yml dist/images.tar.gz \
    dist/coverage*.json dist/reports/*.xml
