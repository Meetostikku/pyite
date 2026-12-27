# pyite/kube-images: the lab registry node `reg` of the Kubernetes labs that need images pyite/kube doesn't carry
# (Calico, Cilium and its ClusterMesh API server, the Gateway API echo server, iperf3, NodeLocal DNSCache, and the
# PYITE debug toolbox). One copy on disk for every lab, pulled over the lab LAN:
# each k3s node's /etc/rancher/k3s/registries.yaml mirrors quay.io (and registry.k8s.io and docker.io where a lab
# uses them; later ghcr.io) to http://<reg>:5000, so no packet leaves the VM. Plan: pyite-agents/plans/k8s/PLAN.md
# §6 (D3); issue #1462.
#   - CNCF Distribution 3 (`registry:3`, Apache-2.0), pinned by its multi-architecture index digest, unchanged
#   - its storage (/var/lib/registry) filled at build time with the images below, for the build's own
#     architecture only, under their upstream names and tags
# Built by scripts/install.sh. lock.txt is the registry image's own Alpine packages (nothing is added).

# registry:3 (multi-architecture index digest)
FROM registry@sha256:5632e29d4a6e320ed59c1a137df0eb5180f5902d27f737f7ff0e337b5c4efa04 AS reg

# The debug toolbox for `kubectl debug` ephemeral containers (pyite.test/toolbox:1): Alpine 3.20 with dig and
# nslookup (bind-tools), curl, tcpdump, ip and ss (iproute2), plus BusyBox's ping, wget, nc and sh. About 10 MB
# compressed (36 Alpine packages, 26 MB on disk), against 27 MB for wbitt/network-multitool's minimal image (which
# also starts nginx on port 80 inside the pod it joins) and 165 MB for nicolaka/netshoot. Its command is /bin/sh,
# so `kubectl debug -it <pod> --image=pyite.test/toolbox:1 --profile=netadmin` opens a shell (netadmin gives tcpdump
# NET_ADMIN and NET_RAW). The top-level packages are pinned to their Alpine 3.20 versions. pyite.test is a name
# reserved for testing (RFC 2606), so it never resolves to a real registry: a lab's registries.yaml mirrors it to
# reg. The image is put together from this stage's files in the fill stage below (one layer, no Docker needed).
FROM alpine@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc AS toolbox
RUN apk add --no-cache bind-tools=9.18.49-r0 curl=8.14.1-r2 tcpdump=4.99.4-r1 iproute2-minimal=6.9.0-r0 \
      iproute2-ss=6.9.0-r0 && \
    for t in dig nslookup curl tcpdump ip ss; do command -v "$t" >/dev/null || exit 1; done && \
    ip -V | grep -q 6.9.0 && rm -rf /var/cache/apk/*

FROM alpine@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc AS fill
ARG TARGETARCH
RUN apk add --no-cache skopeo tar
COPY --from=toolbox / /toolbox/
COPY --from=reg /bin/registry /bin/registry
COPY --from=reg /etc/distribution/config.yml /etc/distribution/config.yml
# Calico v3.33.1 (Apache-2.0): every image its manifests/calico.yaml names. Cilium 1.20.6 (Apache-2.0): every image
# `helm template` of its chart names with Hubble's relay and UI on (the values in images/kube/cilium-values.yaml).
# Each source is pinned by its multi-architecture index digest; the copy keeps only this build's architecture and
# the upstream tag, so its digest is no longer the index's: the labs name these images by tag only (Cilium's
# values set useDigest: false for each). The Gateway API conformance echo server (Apache-2.0, kubernetes-sigs/
# gateway-api), v1.5.1, the tag Gateway API v1.6.3's conformance manifests pin (conformance/base/manifests.yaml),
# for k8s-gateway: its labs' registries.yaml mirror
# registry.k8s.io to reg as well as quay.io. iperf3 3.22.1 for pods (networkstatic/iperf3, about 34 MB, rebuilt
# from ESnet's iperf3 release on Debian trixie-slim; no PYITE image is a pod image with iperf3), for the Cilium
# datapath runs. Labs using this docker.io image mirror docker.io to reg too (reg
# keeps docker.io's and quay.io's names side by side: they are different repositories). NodeLocal DNSCache's
# k8s-dns-node-cache 1.26.8 (Apache-2.0), the tag kubernetes v1.37.4's nodelocaldns.yaml names (that manifest is in
# pyite/kube's /opt/pyite). Cilium 1.20.6's clustermesh-apiserver (Apache-2.0, the chart's own pin): one image runs
# its etcd, etcd-init and apiserver containers; with clustermesh.apiserver.tls.auto.method=helm (the chart's default)
# Helm makes the certificates, so the certgen image isn't needed. For netpol-calico-whisker's operator install of Calico v3.33.1: the
# Tigera operator v1.44.1 (Apache-2.0, the version v3.33.1's tigera-operator.yaml names) and Calico Whisker's UI
# image; v3.33's operator runs everything else (Typha, kube-controllers, Goldmane, Whisker's backend, CSI) from
# quay.io/calico/calico and quay.io/calico/node above (tigera/operator v1.44.1 pkg/components/calico.go).
# Whereabouts v0.9.4 (Apache-2.0, k8snetworkplumbingwg/whereabouts) for cni-flannel-backends' whereabouts step, from
# ghcr.io: its labs' registries.yaml mirror ghcr.io to reg (the manifests in pyite/kube's /opt/pyite/whereabouts).
RUN <<'SH'
set -e
/bin/registry serve /etc/distribution/config.yml >/tmp/reg.log 2>&1 & pid=$!
for _ in $(seq 1 30); do wget -q -O- http://127.0.0.1:5000/v2/ >/dev/null 2>&1 && break; sleep 1; done
while read -r ref tag; do
  name=${ref#*/}; name=${name%@*}
  skopeo copy --quiet --override-arch "$TARGETARCH" --dest-tls-verify=false \
    "docker://$ref" "docker://127.0.0.1:5000/$name:$tag"
  echo "copied $name:$tag"
done <<'LIST'
quay.io/calico/calico@sha256:fc7c26a079896ada2bea3b0bd7732430e0b095a9af726ed2150fe0894d748d4b v3.33.1
quay.io/calico/node@sha256:1820b229f4aa6192bd2fc73930fcebd724387e6b8ff944c45061e81529bbd337 v3.33.1
quay.io/calico/third-party-cni-plugins@sha256:3e1f07559df83c36cc3ff6db7d288e8893893ea9517434d5d9cf1e326737b6f3 v3.33.1
quay.io/cilium/cilium@sha256:1c74d06a0214bb81b427a4b1f975834664348aad8519b0a1b070b90a0db6fee7 v1.20.6
quay.io/cilium/operator-generic@sha256:f921e4fa5085f5b9f4d58778e41abe523c67ddc06903968c28554506fb37ad6c v1.20.6
quay.io/cilium/hubble-relay@sha256:7fbe96cdbc3662a598a8dfb3e547f877822402a108b617d757041d0f1a0166b6 v1.20.6
quay.io/cilium/hubble-ui@sha256:1773bca237e3fc3d922b50f6d0e40ef17f8eca3fe5cd1abc6620eef88a640346 v0.13.7
quay.io/cilium/hubble-ui-backend@sha256:e47a10fb74ee01ac6230895dafb2f180558fbfc4ff3cc0409e767ee995525b0f v0.13.7
docker.io/networkstatic/iperf3@sha256:e449b7d4aa1e06076cb7645308bee5e25f7ad430741aa3e3c1fe2c592d6ea2f6 3.22.1
registry.k8s.io/gateway-api/echo-basic@sha256:1930f87f9a037f8acadc37e79185bb217614d9674304e3c1f6074aec8ff6b8dc v1.5.1
registry.k8s.io/dns/k8s-dns-node-cache@sha256:bc6e64e2c85956af2fcc0aa720086410d41b4f31f378c9a92646fecc85cd4739 1.26.8
quay.io/cilium/clustermesh-apiserver@sha256:149c0dd2a31e224b10c6f2edad0182738943d348c818e667378923c9880114ad v1.20.6
quay.io/tigera/operator@sha256:6ab9a5d52aa88bda4279605c40c6fd4b722007f10d683cd8324fd9fbe1b68969 v1.44.1
quay.io/calico/whisker@sha256:941ce3169c2d381ee4b9f65b7cdcd27fab9d5c8e9a123284fd09a450695ff721 v3.33.1
quay.io/cilium/cilium-envoy@sha256:1e8c95f83ea8b4837790e8277d0cacf585e8dfca29bcb0807967bc1a2c6e8411 v1.39.6-1797429936-be3ad306cce229ce1db92133f22896ce20ebaae8
ghcr.io/k8snetworkplumbingwg/whereabouts@sha256:f279fd7dc1124d7819330fb2e07357990b2b4c5d8733aef1b028573c29f05e14 v0.9.4
LIST
# the toolbox: a docker-archive (one layer tar, its config, manifest.json) that skopeo pushes like any image
mkdir -p /tmp/tb && cd /tmp/tb
tar --numeric-owner --sort=name --mtime=@0 -C /toolbox --exclude='./proc/*' --exclude='./sys/*' --exclude='./dev/*' -cf layer.tar .
diff=$(sha256sum layer.tar | cut -d' ' -f1)
printf '{"architecture":"%s","os":"linux","config":{"Env":["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"],"Cmd":["/bin/sh"],"Labels":{"org.opencontainers.image.title":"PYITE debug toolbox","org.opencontainers.image.base.name":"docker.io/library/alpine:3.20"}},"rootfs":{"type":"layers","diff_ids":["sha256:%s"]}}' \
  "$TARGETARCH" "$diff" > config.json
printf '[{"Config":"config.json","RepoTags":["pyite.test/toolbox:1"],"Layers":["layer.tar"]}]' > manifest.json
tar -cf /tmp/toolbox.tar manifest.json config.json layer.tar
skopeo copy --quiet --dest-tls-verify=false docker-archive:/tmp/toolbox.tar docker://127.0.0.1:5000/toolbox:1
echo "copied toolbox:1"
cd / && rm -rf /tmp/tb /tmp/toolbox.tar
kill "$pid"
SH

FROM registry@sha256:5632e29d4a6e320ed59c1a137df0eb5180f5902d27f737f7ff0e337b5c4efa04
COPY --from=fill /var/lib/registry /var/lib/registry
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
