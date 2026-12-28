# pyite/docker: the PYITE host node plus a Docker Engine, for platform-docker.
# Docker's static binaries come from the official docker:dind image (Moby, Apache-2.0); dockerd needs
# the iptables command (Alpine's iptables uses the nf_tables backend). busybox-extras adds httpd for the
# tiny image the lab builds offline inside the node, so the lab never pulls from a registry;
# util-linux-misc adds lsns.
# Built by scripts/install.sh after pyite/host (it starts FROM pyite/host).
# docker 27.5.1-dind
FROM docker@sha256:aa3df78ecf320f5fafdce71c659f1629e96e9de0968305fe1de670e0ca9176ce AS docker
FROM pyite/host:latest
RUN apk add --no-cache iptables ip6tables busybox-extras util-linux-misc
COPY --from=docker /usr/local/bin/dockerd /usr/local/bin/containerd /usr/local/bin/containerd-shim-runc-v2 \
     /usr/local/bin/runc /usr/local/bin/docker /usr/local/bin/docker-proxy /usr/local/bin/docker-init \
     /usr/local/bin/
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
