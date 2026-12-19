# pyite/netbox-db: the PostgreSQL node of the NetBox labs (labs/auto-sot), pre-migrated so a lab's NetBox starts in
# seconds instead of minutes (the first start of NetBox 4.7.7 runs every migration: 145 s in the PYITE VM).
#   - the official image postgres:18-alpine (PostgreSQL 18.7, PostgreSQL License), pinned by its multi-architecture
#     index digest (the build ~/Workspace/netbox-lab runs), everything in it unchanged
#   - plus netbox-base.sql.gz in /docker-entrypoint-initdb.d, which the image's own entrypoint restores when the
#     node starts with an empty data directory (every lab start): NetBox 4.7.7's schema after every migration, the
#     superuser `admin` and one v2 API token (key pyitelabkey1), nothing else. Lab-only test credentials: the
#     password, the token and the pepper its hash needs (API_TOKEN_PEPPER_1) are in the labs' topology files.
# Remake the dump after changing pyite/netbox's NetBox version: images/netbox-db/make-dump.sh (in the PYITE VM).
# Built by scripts/install.sh. lock.txt is the PostgreSQL image's own Alpine packages (nothing is added).

# postgres:18-alpine (the multi-architecture index digest)
FROM postgres@sha256:160c9d77c84f677c94b26bd4756374f9e5a482a2d225b727776e4d8ad864bf58
COPY netbox-base.sql.gz /docker-entrypoint-initdb.d/netbox-base.sql.gz
RUN postgres --version | grep -q ' 18[.]7$' && gzip -t /docker-entrypoint-initdb.d/netbox-base.sql.gz
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
