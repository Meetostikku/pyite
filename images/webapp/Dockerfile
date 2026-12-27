# pyite/webapp: the vulnerable web application of the web security labs (labs/cyber-web): OWASP Juice Shop, a
# deliberately insecure online shop maintained by OWASP (MIT), on the pyite/linux node.
#   - everything pyite/linux has (systemd as process 1, nf-links, pyite-init, nginx, curl): a lab node uses it as a
#     pyite/linux node (group: host, exec: [pyite-init], configs/<node>.sh bound to /pyite-init.sh)
#   - Juice Shop 20.5.0 in /juice-shop with its own Node.js 24 in /nodejs, copied unchanged from the project's
#     official image; juice-shop.service runs it on port 3000, left disabled: the lab that uses it starts it
#   - NODE_ENV=unsafe (the project's own config/unsafe.yml, challenges.safetyMode disabled): in a container Juice
#     Shop otherwise turns off its 18 challenges that could harm a shared host (XSS, XXE, RCE, SSTI, NoSQL...),
#     and a lab node is an isolated container with no route out. It is never published on a host port.
# The official image is distroless (no shell, no ip, no package manager), so it can't be a lab node by itself: PYITE
# configures a node's links and management route with a shell, and the lock check needs dpkg.
# Built by scripts/install.sh after pyite/linux. Inputs, each pinned: FROM pyite/linux:latest (its own lock), and the
# Juice Shop image by its multi-architecture index digest. lock.txt is pyite/linux's packages (nothing is added).

# bkimminich/juice-shop:v20.5.0 (the multi-architecture index digest)
FROM bkimminich/juice-shop@sha256:c9fee339f833aafdcd7da115c9b99409f2766de5e2882f0267838efafbfedd09 AS juice-shop

FROM pyite/linux:latest
# the image's files as they are (its writable folders belong to uid 65532, the image's nonroot user)
COPY --from=juice-shop /juice-shop /juice-shop
COPY --from=juice-shop /nodejs /nodejs
COPY juice-shop.service /etc/systemd/system/juice-shop.service
RUN useradd --system --uid 65532 --home-dir /juice-shop --no-create-home --shell /usr/sbin/nologin juice-shop && \
    /nodejs/bin/node --version | grep -qx v24.22.3 && \
    grep -q '"version": "20.5.0"' /juice-shop/package.json && \
    test -f /juice-shop/config/unsafe.yml
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
