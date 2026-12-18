# pyite/kube: the PYITE host node plus k3s (a small Kubernetes distribution, Apache-2.0), for the
# platform-kubernetes series. k3s's binaries (kubelet, containerd, runc, flannel, CNI plugins,
# kube-proxy, kube-router's network policy controller, kubectl, crictl) come from the official
# rancher/k3s image. The container images the labs run (the pause sandbox, CoreDNS, BusyBox, MetalLB,
# Traefik) are fetched with skopeo when this image is built and placed where k3s imports them at
# start, so a running lab never pulls. The MetalLB and Gateway API manifests go to /opt/pyite.
# Built by scripts/install.sh after pyite/host (it starts FROM pyite/host).
# k3s v1.31.6-k3s1
FROM rancher/k3s@sha256:654b028f2d213cf1ba28b4c69ed41bada00796a9c4b065c0a21bc93ac36fc49b AS k3s

# alpine 3.20 (the multi-architecture index digest)
FROM alpine@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc AS images
ARG TARGETARCH
RUN apk add --no-cache skopeo curl && mkdir -p /out /manifests && \
    # each image by its tag (the name k3s knows it by) and its multi-architecture index digest (what is fetched)
    for i in docker.io/rancher/mirrored-pause:3.6@sha256:74c4244427b7312c5b901fe0f67cbc53683d06f4f24c6faee65d4182bf0fa893 \
             docker.io/rancher/mirrored-coredns-coredns:1.12.0@sha256:82979ddf442c593027a57239ad90616deb874e90c365d1a96ad508c2104bdea5 \
             docker.io/library/busybox:1.36.1@sha256:73aaf090f3d85aa34ee199857f03fa3a95c8ede2ffd4cc2cdb5b94e566b11662 \
             docker.io/library/traefik:v3.3.4@sha256:cc11989f418e2cfe5e60fc40c92c1813be847f58eda15eced7d5ac890255ad9e \
             quay.io/metallb/controller:v0.14.9@sha256:86261567e5ff03978893bf03ea865275283ad1e3f0f20dd342ed501b651fdf78 \
             quay.io/metallb/speaker:v0.14.9@sha256:b09a1dfcf330938950b65115cd58f6989108c0c21d3c096040e7fe9a25a92993; do \
      tag=${i%@*}; n=${tag#*/}; \
      skopeo copy --override-os linux --override-arch "${TARGETARCH}" "docker://${tag%:*}@${i#*@}" \
        "docker-archive:/out/$(echo "$n" | tr '/:' '__').tar:$tag" ; \
    done && \
    curl -fsSL -o /manifests/metallb-native.yaml \
      https://raw.githubusercontent.com/metallb/metallb/v0.14.9/config/manifests/metallb-native.yaml && \
    curl -fsSL -o /manifests/gateway-api.yaml \
      https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.2.1/standard-install.yaml && \
    printf '%s  %s\n' 951065e85692aa106f1bb5d5a487d9306154923a794ab1d82122881cbaf588e4 /manifests/metallb-native.yaml \
      97598bf6ab3b33b9b5c5432bdd24de091e4e9c3aa0575ebb0710a2a19cd64d64 /manifests/gateway-api.yaml | sha256sum -c -

FROM pyite/host:latest
RUN apk add --no-cache util-linux-misc
COPY --from=k3s /bin/ /opt/k3s/bin/
COPY --from=images /out/ /var/lib/rancher/k3s/agent/images/
COPY --from=images /manifests/ /opt/pyite/
COPY traefik.yaml /opt/pyite/traefik.yaml
ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/k3s/bin:/opt/k3s/bin/aux \
    CRI_CONFIG_FILE=/var/lib/rancher/k3s/agent/etc/crictl.yaml \
    KUBECONFIG=/etc/rancher/k3s/k3s.yaml
# containerd's overlay snapshotter can't stack on the container's own overlay root: real volumes
VOLUME ["/var/lib/rancher/k3s", "/var/lib/kubelet", "/var/lib/cni"]
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
