# pyite/opensearch-dashboards: OpenSearch Dashboards 3.10.0 (Apache-2.0), the official image pinned by its
# multi-architecture digest, for the hands-on OpenSearch log lab. In the optional image set `opensearch`, with
# pyite/opensearch (same release). As in images/opensearch: iproute added, the container runs as root, and
# pyite-start.sh starts Dashboards' own entrypoint as user 1000.
#
# On a bump: change OSD_IMAGE (same release as images/opensearch), the package versions, then regenerate
# lock.txt (scripts/dev/image-locks.sh).
ARG OSD_IMAGE=opensearchproject/opensearch-dashboards@sha256:e4370aec7ab2eef7b99678101d0fa0c686669f3d85817bfefc97f5822ac05393
FROM ${OSD_IMAGE}
USER root
RUN dnf install -y -q --setopt=install_weak_deps=False iproute-6.10.0-319.amzn2023.0.1 \
      && dnf clean all && rm -rf /var/cache/dnf
COPY --chmod=755 pyite-start.sh /usr/local/bin/pyite-start.sh
ENTRYPOINT ["/usr/local/bin/pyite-start.sh"]
CMD ["opensearch-dashboards"]
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
