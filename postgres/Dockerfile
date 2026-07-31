# PostgreSQL for ABRA Flexi, with TLS required on all TCP connections.
#
# TLS is terminated by pgbouncer inside the flexibee container, so every
# connection arriving here is encrypted regardless of which FlexiBee code path
# produced it - including the raw JDBCServer relay used by the desktop client,
# which cannot speak TLS itself.
#
# The stock image only ships en_US.utf8, but FlexiBee initialises its cluster
# with cs_CZ.utf8 and depends on Czech collation for correct sorting.
FROM postgres:15-bookworm

RUN set -eux; \
    localedef -i cs_CZ -c -f UTF-8 -A /usr/share/locale/locale.alias cs_CZ.UTF-8

ENV LANG=cs_CZ.utf8

COPY initdb/10-require-ssl.sh /docker-entrypoint-initdb.d/10-require-ssl.sh
COPY entrypoint-tls.sh pg-tls-hba.sh /usr/local/bin/
RUN chmod +x /usr/local/bin/entrypoint-tls.sh /usr/local/bin/pg-tls-hba.sh \
        /docker-entrypoint-initdb.d/10-require-ssl.sh

ENTRYPOINT ["/usr/local/bin/entrypoint-tls.sh"]
CMD ["postgres", \
     "-c", "ssl=on", \
     "-c", "ssl_cert_file=/etc/postgresql/tls/server.crt", \
     "-c", "ssl_key_file=/etc/postgresql/tls/server.key"]
