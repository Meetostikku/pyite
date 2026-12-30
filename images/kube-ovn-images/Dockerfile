# pyite/kube-ovn-images: the lab registry node `reg` of k8sops-ovn-kubernetes only. It holds what OVN-Kubernetes
# needs and pyite/kube and pyite/kube-images don't carry, so those two shared images stay unchanged:
#   - CNCF Distribution 3 (`registry:3`, Apache-2.0), pinned by its multi-architecture index digest, unchanged
#     (the same base as pyite/kube-images)
#   - OVN-Kubernetes's image ghcr.io/ovn-kubernetes/ovn-kubernetes/ovn-kube-ubuntu of the release-1.4 branch
#     (Apache-2.0; the one image every OVN-Kubernetes pod runs: ovnkube, OVN and Open vSwitch on Ubuntu), pinned by
#     its index digest and copied for the build's own architecture under its upstream name and tag, so the lab's
#     registries.yaml mirrors ghcr.io to reg and nothing is pulled from the internet
#   - OVN-Kubernetes v1.4.0's Helm chart (helm/ovn-kubernetes of the release's source archive, sha256 pinned),
#     pushed into the same registry as an OCI artifact, charts/ovn-kubernetes:1.4.0. The lab's cp pulls it with
#     pyite/kube's Helm: `helm pull oci://192.168.1.5:5000/charts/ovn-kubernetes --version 1.4.0 --plain-http`.
#     The chart has no values.yaml (its default-values annotation names values-single-node-zone.yaml), so the lab
#     pulls it with --untar and installs from the folder with that file.
# The fill stage's Helm v3.22.2 (Apache-2.0, sha256 pinned per architecture, the same release as pyite/kube's)
# only packages and pushes the chart; it is not in the image. Built by scripts/install.sh. lock.txt is the
# registry image's own Alpine packages (nothing is added).

# registry:3 (multi-architecture index digest)
FROM registry@sha256:5632e29d4a6e320ed59c1a137df0eb5180f5902d27f737f7ff0e337b5c4efa04 AS reg

FROM alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS fill
ARG TARGETARCH
RUN apk add --no-cache skopeo tar curl
COPY --from=reg /bin/registry /bin/registry
COPY --from=reg /etc/distribution/config.yml /etc/distribution/config.yml
RUN <<'SH'
set -e
case "$TARGETARCH" in
  amd64) h=ceb5ab7ba9f8e973a79c23fe68b5932dbf4f943cb2de0679aaf54e68794a9ffd ;;
  arm64) h=1206981b10ab2ec836a94c9b9041712baf465d58bf89841d57366d4e04c80e7d ;;
  *) echo "no pins for $TARGETARCH" >&2; exit 1 ;;
esac
mkdir -p /tmp/o && cd /tmp/o
curl -fsSL -o helm.tgz "https://get.helm.sh/helm-v3.22.2-linux-${TARGETARCH}.tar.gz"
curl -fsSL -o ovnk.tgz https://github.com/ovn-kubernetes/ovn-kubernetes/archive/refs/tags/v1.4.0.tar.gz
printf '%s  %s\n' "$h" helm.tgz \
  c807488a6cf9b3d690fcb61d8c607ffbe455f5d7bf28a85c3031ff327d3b935e ovnk.tgz | sha256sum -c -
tar -xzf helm.tgz && install -m 755 "linux-${TARGETARCH}/helm" /usr/local/bin/helm
tar -xzf ovnk.tgz ovn-kubernetes-1.4.0/helm/ovn-kubernetes
grep -qx 'version: 1.4.0' ovn-kubernetes-1.4.0/helm/ovn-kubernetes/Chart.yaml
helm package ovn-kubernetes-1.4.0/helm/ovn-kubernetes -d /tmp/o/pkg
/bin/registry serve /etc/distribution/config.yml >/tmp/reg.log 2>&1 & pid=$!
for _ in $(seq 1 30); do wget -q -O- http://127.0.0.1:5000/v2/ >/dev/null 2>&1 && break; sleep 1; done
while read -r ref tag; do
  name=${ref#*/}; name=${name%@*}
  skopeo copy --quiet --override-arch "$TARGETARCH" --dest-tls-verify=false \
    "docker://$ref" "docker://127.0.0.1:5000/$name:$tag"
  echo "copied $name:$tag"
done <<'LIST'
ghcr.io/ovn-kubernetes/ovn-kubernetes/ovn-kube-ubuntu@sha256:13aa9ea117160f079b436e761f7746871030992181f69a7b9d112f61d769c286 release-1.4
LIST
HELM_CONFIG_HOME=/tmp/o/helm helm push /tmp/o/pkg/ovn-kubernetes-1.4.0.tgz oci://127.0.0.1:5000/charts --plain-http
wget -q -O- http://127.0.0.1:5000/v2/charts/ovn-kubernetes/tags/list | grep -q '"1.4.0"'
echo "pushed charts/ovn-kubernetes:1.4.0"
kill "$pid"
cd / && rm -rf /tmp/o
SH

FROM registry@sha256:5632e29d4a6e320ed59c1a137df0eb5180f5902d27f737f7ff0e337b5c4efa04
COPY --from=fill /var/lib/registry /var/lib/registry
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
