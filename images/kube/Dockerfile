# pyite/kube: the PYITE host node plus k3s (a small Kubernetes distribution, Apache-2.0), for the
# platform-kubernetes series. k3s's binaries (kubelet, containerd, runc, flannel, CNI plugins,
# kube-proxy, kube-router's network policy controller, kubectl, crictl) come from the official
# rancher/k3s image. The container images the labs run (the pause sandbox, CoreDNS, BusyBox, MetalLB,
# Traefik) are fetched with skopeo when this image is built and placed where k3s imports them at
# start, so a running lab never pulls. MetalLB is v0.16.2: v0.14.9's CRDs give the ASN fields format int32 with a
# uint32 maximum, which Kubernetes 1.37 refuses (Gitea #1473). The MetalLB, Gateway API, Calico (manifest and
# operator) and NodeLocal DNSCache manifests go to /opt/pyite.
# Built by scripts/install.sh after pyite/host (it starts FROM pyite/host).
# k3s v1.37.4-k3s1 (Dec 16, 2026, the newest stable minor; the pause and CoreDNS tags below are the ones its
# k3s-images.txt names, so the sandbox and DNS images it asks for are already imported)
FROM rancher/k3s@sha256:df13d70f3ae9f8b4fc60516ef6c78d6f7da7367e41016611ed9a7f2e9b804f9a AS k3s

# alpine 3.25.1 (the multi-architecture index digest)
FROM alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS images
ARG TARGETARCH
RUN apk add --no-cache skopeo curl && mkdir -p /out /manifests && \
    # each image by its tag (the name k3s knows it by) and its multi-architecture index digest (what is fetched)
    for i in docker.io/rancher/mirrored-pause:3.10.2@sha256:f548e0e8e3dc1896ca956272154dde3314e8cc4fde0a57577ee9fa1c63f5baf4 \
             docker.io/rancher/mirrored-coredns-coredns:1.15.0@sha256:0a9d8c8ddf34347eb59aad9a8784f0710de88d6d112726d11d271f9bc6daca26 \
             docker.io/library/busybox:1.36.1@sha256:73aaf090f3d85aa34ee199857f03fa3a95c8ede2ffd4cc2cdb5b94e566b11662 \
             docker.io/library/traefik:v3.3.4@sha256:cc11989f418e2cfe5e60fc40c92c1813be847f58eda15eced7d5ac890255ad9e \
             quay.io/metallb/controller:v0.16.2@sha256:34a6f107f29c4fc6e9d084a7f3bdb781aae7b5ee2b534195a2775ab68c09c503 \
             quay.io/metallb/speaker:v0.16.2@sha256:01666518b091a6651d68891c802db84b2219495d7e0e41c2e61c46f9976be231; do \
      tag=${i%@*}; n=${tag#*/}; \
      skopeo copy --retry-times 3 --override-os linux --override-arch "${TARGETARCH}" "docker://${tag%:*}@${i#*@}" \
        "docker-archive:/out/$(echo "$n" | tr '/:' '__').tar:$tag" || exit 1; \
    done && \
    # #2949: a failed copy used to be ignored (the loop's status is its last copy's); a build on the Windows VM came
    # out without the pause image, and every pod there stayed ContainerCreating. All six must be here.
    for t in rancher_mirrored-pause_3.10.2 rancher_mirrored-coredns-coredns_1.15.0 library_busybox_1.36.1 \
             library_traefik_v3.3.4 metallb_controller_v0.16.2 metallb_speaker_v0.16.2; do \
      test -s "/out/$t.tar" || { echo "missing /out/$t.tar" >&2; exit 1; }; \
    done && \
    curl -fsSL -o /manifests/metallb-native.yaml \
      https://raw.githubusercontent.com/metallb/metallb/v0.16.2/config/manifests/metallb-native.yaml && \
    curl -fsSL -o /manifests/gateway-api.yaml \
      https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.2.1/standard-install.yaml && \
    # Calico v3.33.1's manifest install (k8s-routing): its images come from the lab registry node (pyite/kube-images)
    curl -fsSL -o /manifests/calico.yaml \
      https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/calico.yaml && \
    # NodeLocal DNSCache (Apache-2.0), the manifest kubernetes v1.37.4 ships (cluster/addons/dns/nodelocaldns); its
    # image, registry.k8s.io/dns/k8s-dns-node-cache:1.26.8, comes from the lab registry node. A lab fills in three
    # placeholders before applying it (kubernetes.io "Using NodeLocal DNSCache in Kubernetes Clusters"), iptables mode:
    #   __PILLAR__LOCAL__DNS__   the node-local listen address it picks (a link-local one, e.g. 169.254.20.10)
    #   __PILLAR__DNS__DOMAIN__  the cluster domain (cluster.local)
    #   __PILLAR__DNS__SERVER__  the kube-dns Service's ClusterIP (kubectl get svc kube-dns -n kube-system)
    # __PILLAR__CLUSTER__DNS__ and __PILLAR__UPSTREAM__SERVERS__ stay as they are: the node-local-dns pods fill them.
    # (IPVS mode instead deletes ",__PILLAR__DNS__SERVER__" and sets __PILLAR__CLUSTER__DNS__ to the ClusterIP.)
    # Calico v3.33.1's operator install (netpol-calico-whisker: Whisker and Goldmane, which manifest installs don't
    # get), the three files docs.tigera.io's k3s install names for Kubernetes 1.36 or later, in
    # /opt/pyite/calico-operator: the CRDs (v3_projectcalico_org.yaml), the Tigera operator v1.44.1
    # (tigera-operator.yaml) and the example custom resources (custom-resources.yaml). Images from reg.
    mkdir -p /manifests/calico-operator && \
    for f in v3_projectcalico_org tigera-operator custom-resources; do \
      curl -fsSL -o "/manifests/calico-operator/$f.yaml" \
        "https://raw.githubusercontent.com/projectcalico/calico/v3.33.1/manifests/$f.yaml" || exit 1; \
    done && \
    curl -fsSL -o /manifests/nodelocaldns.yaml \
      https://raw.githubusercontent.com/kubernetes/kubernetes/v1.37.4/cluster/addons/dns/nodelocaldns/nodelocaldns.yaml && \
    printf '%s  %s\n' e5f7c268f114c446dc60aaad71b7cabf861f637743e033e354d7d48592807c6d /manifests/metallb-native.yaml \
      97598bf6ab3b33b9b5c5432bdd24de091e4e9c3aa0575ebb0710a2a19cd64d64 /manifests/gateway-api.yaml \
      3368e62807b949438842e31f46c9b6df741731b4c755d0a622dd062b2cb20495 /manifests/calico.yaml \
      4e648f5d7e87dacdb72427ec60fa68461d7ef51debcf0e519146c42ff3afadb8 /manifests/nodelocaldns.yaml \
      1a9327071c6e7e4f3945ec65b7cc519bfff6e4fec5bbbebce3eb21e5073b5917 /manifests/calico-operator/v3_projectcalico_org.yaml \
      45b60c303e2f00c94bf742fe198a83c435157cd7be3e064cae153afae6d54694 /manifests/calico-operator/tigera-operator.yaml \
      4fb598a7fce1ad1f8bbfb9004f5efcdb835082e92e06323cb7b8ce60260ed891 /manifests/calico-operator/custom-resources.yaml \
      | sha256sum -c - && \
    grep -q 'image: quay.io/tigera/operator:v1.44.1' /manifests/calico-operator/tigera-operator.yaml && \
    grep -q 'image: registry.k8s.io/dns/k8s-dns-node-cache:1.26.8' /manifests/nodelocaldns.yaml

# The CNI tools for the k8s-cni module: the containernetworking reference plugins v1.10.0 (k3s ships only seven
# of them, inside one multicall binary), cnitool built from containernetworking/cni v1.3.1, and the Multus CNI
# v4.3.2 thin plugin (one binary; it needs no container image of its own) with its NetworkAttachmentDefinition CRD.
# The reference plugins include dhcp (IPAM through its own `dhcp daemon` on the node) and vrf (both added 2026-12-25 for the
# multus step). Whereabouts v0.9.4 (Apache-2.0, k8snetworkplumbingwg/whereabouts), cluster-wide IPAM: its install
# files from the release tag's doc/crds (the DaemonSet that installs the binary and a kubeconfig on each node, the
# reconciler Deployment and the three CRDs), each sha256 pinned, in /opt/pyite/whereabouts/, with the image tag
# set from :latest to v0.9.4; the image comes from reg (images/kube-images).
# golang 1.26 on alpine 3.23 (the multi-architecture index digest)
FROM golang@sha256:23f198931d4bd83b4f5a613bd75656257ae8bf832dcbc2db80e1050b5219ca2a AS cni
ARG TARGETARCH
RUN apk add --no-cache curl && mkdir -p /out/bin /out/manifests && \
    CGO_ENABLED=0 GOBIN=/out/bin go install github.com/containernetworking/cni/cnitool@v1.3.1 && \
    case "$TARGETARCH" in \
      arm64) p=4f25d7f136be368746185fba6557d799cf3e1890f7556d450744ea20d300d68c; m=2af3dd587a87423be74a70c23f1ddee56dedc424fde9d7edbcf330131fe9db10 ;; \
      amd64) p=ce8603d6a1bd448efba5bd6dc44f38dce349f821aa57e1bb354b52628ebf1853; m=6775a43348e17d08b1be6dea2fc2185af418ece7149a94a469c0787f2e486ad8 ;; \
      *) echo "no pins for $TARGETARCH" >&2; exit 1 ;; \
    esac && \
    curl -fsSL -o /tmp/plugins.tgz "https://github.com/containernetworking/plugins/releases/download/v1.10.0/cni-plugins-linux-${TARGETARCH}-v1.10.0.tgz" && \
    curl -fsSL -o /tmp/multus.tgz "https://github.com/k8snetworkplumbingwg/multus-cni/releases/download/v4.3.2/multus-cni_4.3.2_linux_${TARGETARCH}.tar.gz" && \
    curl -fsSL -o /tmp/multus-daemonset.yml https://raw.githubusercontent.com/k8snetworkplumbingwg/multus-cni/v4.3.2/deployments/multus-daemonset.yml && \
    printf '%s  %s\n' "$p" /tmp/plugins.tgz "$m" /tmp/multus.tgz \
      801f63ecb8891a24a48116570b843dfdae6472478cf943f57bb620c2f8399a43 /tmp/multus-daemonset.yml | sha256sum -c - && \
    tar -xzf /tmp/plugins.tgz -C /out/bin ./bridge ./host-local ./loopback ./portmap ./bandwidth ./tuning ./macvlan ./ipvlan ./ptp ./static ./vlan ./firewall ./host-device ./sbr ./dummy ./dhcp ./vrf && \
    tar -xzf /tmp/multus.tgz -C /tmp && cp "/tmp/multus-cni_4.3.2_linux_${TARGETARCH}/multus" /out/bin/multus && \
    awk 'BEGIN{RS="\n---\n"} /kind: CustomResourceDefinition/{print}' /tmp/multus-daemonset.yml > /out/manifests/multus-crd.yaml && \
    grep -q network-attachment-definitions /out/manifests/multus-crd.yaml && \
    mkdir -p /out/manifests/whereabouts && \
    for f in daemonset-install reconciler-deployment whereabouts.cni.cncf.io_ippools \
        whereabouts.cni.cncf.io_overlappingrangeipreservations whereabouts.cni.cncf.io_nodeslicepools; do \
      curl -fsSL -o "/out/manifests/whereabouts/$f.yaml" \
        "https://raw.githubusercontent.com/k8snetworkplumbingwg/whereabouts/v0.9.4/doc/crds/$f.yaml" || exit 1; \
    done && \
    printf '%s  %s\n' \
      5c4e4d528cb29f5b1ce0cda304485c6fc51e8187f2cced7c24df97e332803ab2 /out/manifests/whereabouts/daemonset-install.yaml \
      4201b8d320e04af66d23ec42df21a1b328c59af20bedda8e7eb300dd7ee651c4 /out/manifests/whereabouts/reconciler-deployment.yaml \
      8957e53f260e5ee0ad6560743d02c609ff21e15f6c3b23851971522b3bf6027a /out/manifests/whereabouts/whereabouts.cni.cncf.io_ippools.yaml \
      59ff31b1cbe8ff7732160f3f533a71884c4bb03b18d2aa48c97b0a2aadcc4cb0 /out/manifests/whereabouts/whereabouts.cni.cncf.io_overlappingrangeipreservations.yaml \
      30fa5262387a7e66e9fe4e8bc4968d8ec95d160667a3634bf53a91ed0b6b4c74 /out/manifests/whereabouts/whereabouts.cni.cncf.io_nodeslicepools.yaml \
      | sha256sum -c - && \
    sed -i 's#ghcr.io/k8snetworkplumbingwg/whereabouts:latest#ghcr.io/k8snetworkplumbingwg/whereabouts:v0.9.4#' \
      /out/manifests/whereabouts/daemonset-install.yaml /out/manifests/whereabouts/reconciler-deployment.yaml && \
    grep -q 'image: ghcr.io/k8snetworkplumbingwg/whereabouts:v0.9.4' /out/manifests/whereabouts/daemonset-install.yaml && \
    ! grep -q 'whereabouts:latest' /out/manifests/whereabouts/*.yaml

# The Cilium tools (Kubernetes area, PLAN.md §6): Helm v3.22.2 (the newest 3.x) and the Cilium 1.20.6 Helm chart from
# helm.cilium.io, so a lab installs Cilium with no internet (helm install cilium /opt/pyite/charts/cilium-1.20.6.tgz
# -n kube-system -f /opt/pyite/cilium-values.yaml; its images come from the lab registry node, pyite/kube-images),
# the cilium CLI v0.20.3, the Hubble CLI v1.20.6, pwru v1.0.12 (traces a packet through the kernel's functions),
# bpftrace v0.27.1 and bpftool v7.8.1 (k8s-ebpf: lists eBPF programs and maps, tcx attachments included).
# bpftrace's release binary is a self-mounting image (AppImage): it runs in the labs' privileged node containers,
# which have /dev/fuse, but not in this build, so its version isn't run here. For k8s-gateway: grpcurl v1.9.4 (calls gRPC services from the
# command line) and the Gateway API v1.6.3 standard CRDs, the version Cilium 1.20 documents (the Standard file serves
# GatewayClass, Gateway, HTTPRoute, GRPCRoute, TLSRoute, ReferenceGrant, BackendTLSPolicy at v1, so no Experimental
# file), in /opt/pyite/gateway-api/; the v1.2.1 file above stays for platform-kubernetes-ingress's Traefik.
# Each download pinned by its release URL and a sha256 (per architecture for binaries).
FROM alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS cilium
ARG TARGETARCH
RUN apk add --no-cache curl && mkdir -p /out/bin /out/charts /out/doc /out/gateway-api /tmp/c && cd /tmp/c && \
    case "$TARGETARCH" in \
      amd64) ga=x86_64; ba=x86_64; \
        h=ceb5ab7ba9f8e973a79c23fe68b5932dbf4f943cb2de0679aaf54e68794a9ffd; \
        c=b987ad0d195310d3fc96553aa7bcd41d1e97b64713ecdfee3eb48dd27e1ec7d7; \
        u=58859137eee2064053d4d24adb73b16093f09c605ce9460f065b734bfe79aca2; \
        p=1ccaea22d97c283b09d2e2f0329789727c4f1b19aa99723e32b2e12d3a5e6dba; \
        b=c8d570302725bd1a3ed2f23bfa8d83dd78bde95daa98856279343052db5799c9; \
        t=112026bbdf48d0d00ccfc4926e59878d47943f97c197f959f110abe29c898ddc; \
        g=97e13d58d2733a0e62cd2571d1d5f0c02823f0d25282f08bddedf1ad9c5d1736 ;; \
      arm64) ga=arm64; ba=aarch64; \
        h=1206981b10ab2ec836a94c9b9041712baf465d58bf89841d57366d4e04c80e7d; \
        c=fa1bd66b407ec205e88746fc0b17590a247f255bf71bb9dfb0008b14d158f68d; \
        u=c4ba7cf8b8b8f35eca65cdd105db191695a8c34c733a46e141196eddfc94e184; \
        p=997516721a58b4f8ffe3504994cada472c9bcd78f1e819862bf61f1081684378; \
        b=ad159222808d799eaa85424001535836314cf21977a71686b7b7c091b5195672; \
        t=678cc6fdc545f6baf9fc80bbca3ab4cb0efcd3f4d814c6fada00ca0987a4c6b0; \
        g=ad66227d90631da5428b4a5ccf28d63846f0f15649d8b2367df044a59edbb617 ;; \
      *) echo "no pins for $TARGETARCH" >&2; exit 1 ;; \
    esac && \
    curl -fsSL -o helm.tgz "https://get.helm.sh/helm-v3.22.2-linux-${TARGETARCH}.tar.gz" && \
    curl -fsSL -o cilium-1.20.6.tgz https://helm.cilium.io/cilium-1.20.6.tgz && \
    curl -fsSL -o cilium.tgz "https://github.com/cilium/cilium-cli/releases/download/v0.20.3/cilium-linux-${TARGETARCH}.tar.gz" && \
    curl -fsSL -o hubble.tgz "https://github.com/cilium/hubble/releases/download/v1.20.6/hubble-linux-${TARGETARCH}.tar.gz" && \
    curl -fsSL -o pwru.tgz "https://github.com/cilium/pwru/releases/download/v1.0.12/pwru-linux-${TARGETARCH}.tar.gz" && \
    curl -fsSL -o bpftrace "https://github.com/bpftrace/bpftrace/releases/download/v0.27.1/bpftrace-${ba}" && \
    curl -fsSL -o bpftool.tgz "https://github.com/libbpf/bpftool/releases/download/v7.8.1/bpftool-v7.8.1-${TARGETARCH}.tar.gz" && \
    curl -fsSL -o bpftrace-LICENSE https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/LICENSE && \
    curl -fsSL -o grpcurl.tgz "https://github.com/fullstorydev/grpcurl/releases/download/v1.9.4/grpcurl_1.9.4_linux_${ga}.tar.gz" && \
    curl -fsSL -o standard-install.yaml \
      https://github.com/kubernetes-sigs/gateway-api/releases/download/v1.6.3/standard-install.yaml && \
    curl -fsSL -o cilium-cli-LICENSE https://raw.githubusercontent.com/cilium/cilium-cli/v0.20.3/LICENSE && \
    curl -fsSL -o hubble-LICENSE https://raw.githubusercontent.com/cilium/hubble/v1.20.6/LICENSE && \
    curl -fsSL -o pwru-LICENSE https://raw.githubusercontent.com/cilium/pwru/v1.0.12/LICENSE && \
    printf '%s  %s\n' "$h" helm.tgz "$c" cilium.tgz "$u" hubble.tgz "$p" pwru.tgz "$b" bpftrace "$t" bpftool.tgz "$g" grpcurl.tgz \
      356c2b8e286a964dc20995435659ad1095386329974793af10bbfe3eff977fe5 standard-install.yaml \
      f7039072dc5b78e038aa6327deb37f6e74f9a0a659b9a2113e9616aab750d46a cilium-1.20.6.tgz \
      c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4 cilium-cli-LICENSE \
      e9e0aa3b9c60f19ce935634c7b6f07789e5ac7e627127f3764a80334d205aabf hubble-LICENSE \
      f096c31ac0fb2e66df5b7ec20049741ae15accd50c8cd4d100b4db6c9353f6aa pwru-LICENSE \
      cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30 bpftrace-LICENSE | sha256sum -c - && \
    tar -xzf helm.tgz && install -m 755 "linux-${TARGETARCH}/helm" /out/bin/helm && \
    install -D -m 644 "linux-${TARGETARCH}/LICENSE" /out/doc/helm/LICENSE && \
    tar -xzf cilium.tgz -C /out/bin cilium && tar -xzf hubble.tgz -C /out/bin hubble && tar -xzf pwru.tgz -C /out/bin pwru && \
    install -m 755 bpftrace /out/bin/bpftrace && mkdir -p /out/sbin && tar -xzf bpftool.tgz && \
    install -m 755 bpftool /out/sbin/bpftool && cp cilium-1.20.6.tgz /out/charts/ && \
    mkdir grpcurl && tar -xzf grpcurl.tgz -C grpcurl && install -m 755 grpcurl/grpcurl /out/bin/grpcurl && \
    install -D -m 644 grpcurl/LICENSE /out/doc/grpcurl/LICENSE && \
    for r in gatewayclasses gateways httproutes grpcroutes tlsroutes referencegrants backendtlspolicies; do \
      grep -q "name: $r.gateway.networking.k8s.io" standard-install.yaml || exit 1; done && \
    cp standard-install.yaml /out/gateway-api/ && \
    for n in cilium-cli hubble pwru bpftrace; do install -D -m 644 "$n-LICENSE" "/out/doc/$n/LICENSE"; done && \
    cd / && rm -rf /tmp/c

# k8s-ebpf's three eBPF objects, compiled from PYITE's own C sources (images/kube/ebpf) with Clang. Only the objects
# and their sources go to /opt/pyite/ebpf (for reading); the compiler stays in this stage. xdp_bad.o compiles but
# the kernel's verifier refuses to load it (no NULL check after a map lookup: "R0 invalid mem access
# 'map_value_or_null'"), for the troubleshooting labs' verifier log.
FROM alpine@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e AS ebpf
RUN apk add --no-cache clang llvm libbpf-dev linux-headers
COPY ebpf/ /src/
RUN mkdir -p /out/ebpf && cd /src && \
    for f in xdp_drop_9999 pyite_filter xdp_bad; do \
      clang -O2 -g -Wall -Werror -target bpf -c "$f.c" -o "/out/ebpf/$f.o" && cp "$f.c" /out/ebpf/ || exit 1; \
    done && \
    r=$(command -v llvm-readelf || ls /usr/lib/llvm*/bin/llvm-readelf | head -n 1) && \
    "$r" -S /out/ebpf/xdp_drop_9999.o | grep -q ' xdp ' && "$r" -S /out/ebpf/xdp_bad.o | grep -q ' xdp ' && \
    "$r" -S /out/ebpf/pyite_filter.o | grep -q ' tc ' && "$r" -S /out/ebpf/pyite_filter.o | grep -q ' .BTF '

FROM pyite/host:latest
RUN apk add --no-cache util-linux-misc
COPY --from=k3s /bin/ /opt/k3s/bin/
COPY --from=images /out/ /var/lib/rancher/k3s/agent/images/
COPY --from=images /manifests/ /opt/pyite/
COPY traefik.yaml /opt/pyite/traefik.yaml
# the full reference plugin set in /opt/cni/bin (the CNI_PATH the k8s-cni labs use), cnitool on PATH
COPY --from=cni /out/bin/ /opt/cni/bin/
COPY --from=cni /out/manifests/ /opt/pyite/
RUN ln -s /opt/cni/bin/cnitool /usr/local/bin/cnitool
# calicoctl, run from the calico/calico image the node already pulled for Calico itself (k8s-routing)
COPY calicoctl /usr/local/bin/calicoctl
# The Cilium tools and chart (the cilium stage above) and the values file the labs install Cilium with. Each
# binary's version and sha256 join /opt/pyite/binaries.txt (pyite/host starts it), lock.txt's "# bin" section.
COPY --from=cilium /out/bin/ /usr/local/bin/
COPY --from=cilium /out/sbin/ /usr/local/sbin/
COPY --from=ebpf /out/ebpf/ /opt/pyite/ebpf/
COPY --from=cilium /out/charts/ /opt/pyite/charts/
COPY --from=cilium /out/doc/ /usr/share/doc/
COPY --from=cilium /out/gateway-api/ /opt/pyite/gateway-api/
COPY cilium-values.yaml /opt/pyite/cilium-values.yaml
COPY cilium/ /opt/pyite/cilium/
# cilium-dbg on every node: runs that node's cilium-agent's own cilium-dbg through crictl
COPY cilium-dbg /usr/local/bin/cilium-dbg
# The PYITE lab certificate authority (CA) for the TLS labs (k8s-gateway): made here, at every build, so each build has
# its own. A LAB-ONLY key, readable in the image on purpose: it is no secret of anything real and must never sign
# anything outside a lab. The image trusts it too (curl and openssl verify against it once the learner has seen
# --cacert). `pyite-cert <dns-name> [--org <o>]` issues a server certificate it signs, in /root/certs.
COPY pyite-cert /usr/local/bin/pyite-cert
RUN mkdir -p /opt/pyite/lab-ca && \
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -days 3650 -nodes -subj "/CN=PYITE Lab CA" \
      -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign \
      -keyout /opt/pyite/lab-ca/ca.key -out /opt/pyite/lab-ca/ca.crt 2>/dev/null && \
    cp /opt/pyite/lab-ca/ca.crt /usr/local/share/ca-certificates/pyite-lab-ca.crt && update-ca-certificates 2>/dev/null && \
    chmod 755 /usr/local/bin/pyite-cert /usr/local/bin/cilium-dbg && pyite-cert selftest.example >/dev/null && \
    openssl verify -CAfile /opt/pyite/lab-ca/ca.crt -verify_hostname selftest.example /root/certs/selftest.example.crt && \
    rm -rf /root/certs
RUN helm version --template '{{.Version}}' | grep -qx v3.22.2 && \
    cilium version --client | grep -q 'v0[.]20[.]3' && hubble --version | grep -q 'v1[.]20[.]6' && \
    pwru --version | grep -q 'v1[.]0[.]12' && bpftool version | grep -q 'v7[.]8[.]1' && \
    grpcurl --version 2>&1 | grep -q 'v1[.]9[.]4' && \
    for b in bin/helm:3.22.2 bin/cilium:0.20.3 bin/hubble:1.20.6 bin/pwru:1.0.12 bin/bpftrace:0.27.1 sbin/bpftool:7.8.1 \
             bin/grpcurl:1.9.4; do \
      echo "/usr/local/${b%%:*} ${b#*:} $(sha256sum /usr/local/${b%%:*} | cut -d' ' -f1)"; \
    done >> /opt/pyite/binaries.txt
ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/opt/k3s/bin:/opt/k3s/bin/aux \
    CRI_CONFIG_FILE=/var/lib/rancher/k3s/agent/etc/crictl.yaml \
    KUBECONFIG=/etc/rancher/k3s/k3s.yaml
# containerd's overlay snapshotter can't stack on the container's own overlay root: real volumes
VOLUME ["/var/lib/rancher/k3s", "/var/lib/kubelet", "/var/lib/cni"]
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
