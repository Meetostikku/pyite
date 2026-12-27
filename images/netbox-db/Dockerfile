# pyite/netbox-db: the PostgreSQL node of the NetBox labs (labs/auto-sot), pre-migrated so a lab's NetBox starts in
# seconds instead of minutes (the first start of NetBox 4.7.7 runs every migration: 145 s in the PYITE VM).
#   - the official image postgres:18-alpine (PostgreSQL 18.7, PostgreSQL License), pinned by its multi-architecture
#     index digest (the build ~/Workspace/netbox-lab runs), everything in it unchanged
#   - plus netbox-base.sql.gz restored at BUILD time into a data directory shipped in the image (PGDATA below):
#     NetBox 4.7.7's schema after every migration, the superuser `admin` and one v2 API token (key pyitelabkey1),
#     nothing else. A lab's node starts on that directory ("Database directory appears to contain a database;
#     Skipping initialization"), so it restores nothing at lab start: on the Windows laptop the restore at every
#     start took about 6.5 min, longer than the labs' NetBox seed waits (#1962). Lab-only test credentials: the
#     database user, password and name match the labs' topology files (POSTGRES_* there; they no longer change
#     anything once the directory exists), the token and its pepper (API_TOKEN_PEPPER_1) are there too.
# Remake the dump after changing pyite/netbox's NetBox version: images/netbox-db/make-dump.sh (in the PYITE VM).
# Built by scripts/install.sh. lock.txt is the PostgreSQL image's own Alpine packages (nothing is added).

# postgres:18-alpine (the multi-architecture index digest)
FROM postgres@sha256:160c9d77c84f677c94b26bd4756374f9e5a482a2d225b727776e4d8ad864bf58
# the entrypoint stops its init server with pg_ctl, which waits 60 s by default (PGCTLTIMEOUT,
# https://www.postgresql.org/docs/current/app-pg-ctl.html): kept at 600 s for the build's own stop below (#1962)
ENV PGCTLTIMEOUT=600
# PGDATA outside the image's VOLUME /var/lib/postgresql: Docker drops what a build writes under a volume path, so
# the restored directory must live elsewhere to reach the lab's container
ENV PGDATA=/var/lib/pyite-pg/data
COPY netbox-base.sql.gz /tmp/netbox-init/netbox-base.sql.gz
# the image's own init steps (docker-entrypoint.sh, sourced: the same functions its _main runs on an empty
# directory), as postgres, with the labs' user, password and database; then the dump is removed
RUN gzip -t /tmp/netbox-init/netbox-base.sql.gz && \
    mkdir -p /var/lib/pyite-pg && chown postgres:postgres /var/lib/pyite-pg /tmp/netbox-init && \
    gosu postgres env POSTGRES_USER=netbox POSTGRES_PASSWORD=nb-db-lab-pw POSTGRES_DB=netbox bash -ec ' \
      . /usr/local/bin/docker-entrypoint.sh; \
      docker_setup_env; docker_create_db_directories; docker_verify_minimum_env; \
      docker_init_database_dir; pg_setup_hba_conf postgres; \
      export PGPASSWORD=$POSTGRES_PASSWORD; docker_temp_server_start postgres; \
      docker_setup_db; docker_process_init_files /tmp/netbox-init/*; docker_temp_server_stop' && \
    rm -rf /tmp/netbox-init && \
    test -s "$PGDATA/PG_VERSION" && test "$(stat -c %U "$PGDATA")" = postgres && \
    postgres --version | grep -q ' 18[.]7$'
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
