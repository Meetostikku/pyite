# pyite/netbox: NetBox, the source-of-truth application of the auto-sot labs (labs/auto-sot), as a lab node.
#   - the official image netboxcommunity/netbox:v4.7-5.1.2 (NetBox 4.7.7, netbox-docker 5.1.2, Apache-2.0, the
#     release ~/Workspace/netbox-lab runs) pinned by its multi-architecture index digest, everything in it unchanged
#   - plus BusyBox's ip (from the official busybox image, static, GPL-2.0), because PYITE configures a node's lab
#     address and drops its management default route with ip, and the NetBox image has no ip of its own
#   - plus pyite.py in /etc/netbox/config: every feature that calls the Internet off (census, release check,
#     Copilot, the isolated-deployment switch)
# The node's PostgreSQL and Valkey are their own nodes (pulled kinds netbox-db and netbox-cache in images.yaml).
# Built by scripts/install.sh. lock.txt is the NetBox image's own Ubuntu packages (nothing is added with apt).

# busybox:1.37.0-musl (the multi-architecture index digest)
FROM busybox@sha256:ab3c17bffe320906cb217e1ef8d840a2c188a4a133b53216f6f10acb6360981d AS busybox

# netboxcommunity/netbox:v4.7-5.1.2 (the multi-architecture index digest)
FROM netboxcommunity/netbox@sha256:7d19f1abc91d3819b110b387a6610614274d90bfa106ef33c9f30ec46e52bb43
COPY --from=busybox /bin/busybox /usr/local/bin/busybox
COPY pyite.py /etc/netbox/config/pyite.py
RUN ln -s busybox /usr/local/bin/ip && \
    grep -qx 'version: "4.7.7"' /opt/netbox/netbox/release.yaml && \
    /usr/local/bin/ip -4 addr show lo >/dev/null
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
