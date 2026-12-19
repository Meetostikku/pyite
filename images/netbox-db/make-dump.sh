#!/bin/sh
# Remake netbox-base.sql.gz: start pyite/netbox once against an empty PostgreSQL (the pinned postgres image), let it
# run every migration and create the superuser and its API token, then dump the database. Run it in the PYITE VM,
# after building pyite/netbox (scripts/install.sh, or: docker build --build-context pins=images/pins -t
# pyite/netbox:latest images/netbox), then rebuild pyite/netbox-db. It takes about three minutes.
# The values below are the labs' own test credentials (labs/auto-sot/*/configs and the .clab.yml files use the same):
# change one here and there together, or the labs' token stops matching its hash.
set -eu
cd "$(dirname "$0")"
PG=postgres@sha256:160c9d77c84f677c94b26bd4756374f9e5a482a2d225b727776e4d8ad864bf58
VK=valkey/valkey@sha256:032c1b5d24d87497ad29fb4aeaad05205cf04a3659fa2971fb7a0c33644e6fee
NB=${NB_IMAGE:-pyite/netbox:latest}
net=pyite-nbdump-$$
docker network create --internal "$net" >/dev/null   # --internal: no route out while NetBox starts
trap 'docker rm -f "$net-pg" "$net-vk" "$net-nb" >/dev/null 2>&1; docker network rm "$net" >/dev/null 2>&1' EXIT
docker run -d --name "$net-pg" --network "$net" --network-alias pg \
  -e POSTGRES_USER=netbox -e POSTGRES_PASSWORD=nb-db-lab-pw -e POSTGRES_DB=netbox "$PG" >/dev/null
docker run -d --name "$net-vk" --network "$net" --network-alias valkey "$VK" valkey-server --save "" --appendonly no \
  --protected-mode no >/dev/null
docker run -d --name "$net-nb" --network "$net" \
  -e DB_HOST=pg -e DB_NAME=netbox -e DB_USER=netbox -e DB_PASSWORD=nb-db-lab-pw -e MAX_DB_WAIT_TIME=120 \
  -e REDIS_HOST=valkey -e REDIS_CACHE_HOST=valkey -e REDIS_CACHE_DATABASE=1 \
  -e SECRET_KEY=pyite-lab-only-secret-key-0123456789-abcdefghijklmnopqrstuvwxyz \
  -e API_TOKEN_PEPPER_1=pyite-lab-only-pepper-0123456789-abcdefghijklmnopqrstuvwxyz \
  -e SUPERUSER_NAME=admin -e SUPERUSER_EMAIL=admin@example.com -e SUPERUSER_PASSWORD=netbox-lab-pw \
  -e SUPERUSER_API_KEY=pyitelabkey1 -e SUPERUSER_API_TOKEN=pyitelabtoken0123456789abcdefghijklmnopq \
  "$NB" >/dev/null
echo "waiting for NetBox's migrations and superuser (a few minutes)..."
for i in $(seq 1 120); do
  docker logs "$net-nb" 2>&1 | grep -q 'Initialisation is done' && break
  [ "$i" = 120 ] && { docker logs "$net-nb" 2>&1 | tail -20; echo "NetBox did not finish" >&2; exit 1; }
  sleep 5
done
docker exec "$net-pg" pg_dump -U netbox --no-owner --no-privileges netbox | gzip -9n > netbox-base.sql.gz
echo "wrote $(pwd)/netbox-base.sql.gz ($(wc -c < netbox-base.sql.gz) bytes)"
