# pyite/opensearch: OpenSearch 3.10.0 (Apache-2.0), the official image pinned by its multi-architecture digest,
# for the hands-on OpenSearch log lab (syslog-opensearch). Optional: in the image set `opensearch`, which an
# install leaves out unless asked (images.yaml `default: off`; 1.7 GB).
#
# Why not pull it as it is: the official image runs as user 1000 and has no `ip` command, so labctl's start steps
# (addresses on the lab links, no default route) can't run in it. This adds iproute and runs the container as
# root; pyite-start.sh starts OpenSearch's own entrypoint as user 1000 (coreutils' chroot --userspec), since
# OpenSearch refuses to run as root.
#
# Amazon Linux 2023 pins its package repository to the image's release (amazon-linux-repo-cdn's version), so the
# versions below are the ones that release has. Trial T11 (Dec 24): a single node at a 512 MB heap with
# node.store.allow_mmap=false needs no VM sysctl, and rsyslog's omelasticsearch writes to it.
#
# On a bump: change OS_IMAGE (same release as images/opensearch-dashboards), the package versions, then
# regenerate lock.txt (scripts/dev/image-locks.sh).
ARG OS_IMAGE=opensearchproject/opensearch@sha256:02d6d6e40c820ae08233b60540aa5d3d9364d64e2dc724e38d6c8c794879b2a0
FROM ${OS_IMAGE}
USER root
RUN dnf install -y -q --setopt=install_weak_deps=False iproute-6.10.0-319.amzn2023.0.1 \
      && dnf clean all && rm -rf /var/cache/dnf
COPY --chmod=755 pyite-start.sh /usr/local/bin/pyite-start.sh
# the lab's defaults (a node's env can change them): one node, a 512 MB heap, and no memory-mapped store, so the
# VM needs no vm.max_map_count setting
ENV discovery.type=single-node OPENSEARCH_JAVA_OPTS="-Xms512m -Xmx512m" node.store.allow_mmap=false
ENTRYPOINT ["/usr/local/bin/pyite-start.sh"]
CMD ["opensearch"]
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
