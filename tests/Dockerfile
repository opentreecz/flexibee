FROM kcov/kcov:v42@sha256:30c442617f3d8e040bf0ec2cba19cc2ee517b668f3a3d50b2d3de1c435138a8a AS unit
WORKDIR /src
COPY . .
# Exercise the real config writers in a disposable filesystem.
RUN mkdir -p /etc/flexibee /etc/pgbouncer /etc/default && \
    useradd --system --user-group pgbouncer && useradd --system --user-group postgres && \
    ln -s /bin/echo /usr/local/bin/docker-entrypoint.sh
# Separate runs: kcov otherwise attributes identical PostgreSQL scripts to
# just one of the two stacks.
RUN --network=none set -eu; \
    mkdir /report /result; \
    for variant in pgbouncer direct-tls; do \
        dir=/src; if [ "$variant" = direct-tls ]; then dir=/src/direct-tls; fi; \
        kcov --include-path="$dir/docker-entrypoint.sh,$dir/postgres/" \
            --bash-parse-files-in-dir="$dir/postgres" "/report/$variant" /src/tests/unit.sh "$dir"; \
        cp "/report/$variant/unit.sh/coverage.json" "/result/$variant.json"; \
        cp "/report/$variant/unit.sh/cobertura.xml" "/result/$variant.xml"; \
    done

FROM scratch
COPY --from=unit /result/ /
