# pyite/keycloak: Keycloak, the identity provider of the Identity labs (id-sso, id-operations) and of SD-WAN's
# ztna-proxy (plans: one identity provider for both areas), as a lab node.
#   - the official image quay.io/keycloak/keycloak:26.8.4 (Apache-2.0) pinned by its multi-architecture index digest
#   - `kc.sh build` at image build time (Keycloak's "optimized" start): the dev-file database (H2 on the node's own
#     disk, for one-node labs), the health endpoints on; a lab start then skips the build step
#   - the base realm `harbor` (realm-harbor.json, baked by bake-realm.sh): users alice, bob, carol, dave with lab-only passwords, groups
#     staff/ops/helpdesk/contractors, roles user/admin, a `groups` client scope; no clients (each lab adds its own)
#   - BusyBox's ip (static, GPL-2.0), because PYITE sets a node's lab address with ip and the Keycloak image has none
# Keycloak never reaches out: no update checks exist in it, and the lab node has no Internet route.
# Started by the node's init with kc.sh start --optimized and the lab's hostname (its web-proxy origin); the realm
# is already in the database, and each lab adds its own clients with kcadm.sh.

# busybox:1.37.0-musl (the multi-architecture index digest)
FROM busybox@sha256:ab3c17bffe320906cb217e1ef8d840a2c188a4a133b53216f6f10acb6360981d AS busybox

# quay.io/keycloak/keycloak:26.8.4 (26.8.4-2, the multi-architecture index digest)
FROM quay.io/keycloak/keycloak@sha256:d6fa62cdbf02f731d58ecc23d26dc90d3696a7bd839d6452189ad19b454bb165 AS builder
ENV KC_DB=dev-file KC_HEALTH_ENABLED=true KC_METRICS_ENABLED=false
RUN /opt/keycloak/bin/kc.sh build

FROM quay.io/keycloak/keycloak@sha256:d6fa62cdbf02f731d58ecc23d26dc90d3696a7bd839d6452189ad19b454bb165
COPY --from=builder /opt/keycloak/ /opt/keycloak/
COPY --from=busybox /bin/busybox /usr/local/bin/busybox
USER root
RUN ln -s busybox /usr/local/bin/ip && ln -s busybox /usr/local/bin/setsid && ln -s /opt/keycloak/bin/kcadm.sh /usr/local/bin/kcadm.sh && /usr/local/bin/ip -4 addr show lo >/dev/null && \
    mkdir -p /opt/keycloak/data/import && chown -R 1000:0 /opt/keycloak/data
USER 1000
ENV KC_DB=dev-file KC_HEALTH_ENABLED=true \
    JAVA_OPTS_KC_HEAP="-Xms64m -Xmx512m"
# the base realm, baked into the dev-file database (bake-realm.sh); the master realm's admin is a lab-only login
RUN --mount=type=bind,source=realm-harbor.json,target=/opt/keycloak/data/import/realm-harbor.json \
    --mount=type=bind,source=bake-realm.sh,target=/tmp/bake-realm.sh \
    KC_BOOTSTRAP_ADMIN_USERNAME=admin KC_BOOTSTRAP_ADMIN_PASSWORD=Admin-Lab-2026 bash /tmp/bake-realm.sh
# a lab node: PYITE's start steps set addresses and routes (ip), so the node runs as root, like every other lab node
USER root
# the node's command: waits for the lab CA when the lab names one (PYITE_TRUST_URL), then starts Keycloak
COPY --chmod=755 pyite-keycloak-start /usr/local/bin/pyite-keycloak-start
ENTRYPOINT ["/usr/local/bin/pyite-keycloak-start"]
CMD []
