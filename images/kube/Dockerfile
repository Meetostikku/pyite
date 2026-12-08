# pyite/kube: the PYITE host node plus k3s (a small Kubernetes distribution, Apache-2.0), for the
# platform-kubernetes series. k3s's binaries (kubelet, containerd, runc, flannel, CNI plugins,
# kube-proxy, kube-router's network policy controller, kubectl, crictl) come from the official
# rancher/k3s image. The container images the labs run (the pause sandbox, CoreDNS, BusyBox, MetalLB,
# Traefik) are fetched with skopeo when this image is built and placed where k3s imports them at
# start, so a running lab never pulls. The MetalLB and Gateway API manifests go to /opt/pyite.
# Built by scripts/install.sh after pyite/host (it starts FROM pyite/host).
FROM rancher/k3s:v1.31.6-k3s1 AS k3s

FROM alpine:3.20 AS images
ARG TARGETARCH
RUN apk add --no-cache skopeo curl && mkdir -p /out /manifests && \
    for i in docker.io/rancher/mirrored-pause:3.6 docker.io/rancher/mirrored-coredns-coredns:1.12.0 \
             docker.io/library/busybox:1.36.1 docker.io/library/traefik:v3.3.4 \
             quay.io/metallb/controller:v0.14.9 quay.io/metallb/speaker:v0.14.9; do \
      n=${i#*/}; \
      skopeo copy --override-os linux --override-arch "${TARGETARCH}" "docker://$i" \
        "docker-archive:/out/$(echo "$n" | tr '/:' '__').tar:$i" ; \
    done && \
    curl -fsSL -o /manifests/metallb-native.yaml \
      https://raw.githubusercontent.com/metallb/metallb/v0.14.9/config/manifests/metallb-native.yaml && \
    curl -fsSL -o /manifests/gateway-api.yaml \
      https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.2.1/standard-install.yaml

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
