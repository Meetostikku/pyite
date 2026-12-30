# FRR plus lldpd (so FRR nodes appear in LLDP like SR Linux does) and a post-link setup script.
# The management-plane tools (sshd with PAM, pam_radius, net-snmp, chrony) are installed but not
# started: a lab that wants them starts them from its init script (LAB_FORMAT.md, node `init`).
# FRR 10.4.5 (on Alpine 3.22: upstream FRR publishes no image on a newer Alpine; #2758)
ARG FRR_IMAGE=quay.io/frrouting/frr@sha256:b0faf7c8f3d8b09aea1e38f77603c745a66dbf5e26ef9718527c2fbb53cc3aed

# pam_radius isn't packaged for Alpine: build the FreeRADIUS project's release (BSD licence).
FROM ${FRR_IMAGE} AS pam-radius
ARG PAM_RADIUS_TAG=release_3_0_0 PAM_RADIUS_SHA256=264dfb845c6e5ab68dd18d2e2729d9013184c7d9b4871e907784479e807c8958
RUN apk add --no-cache build-base linux-pam-dev curl automake && \
    curl -fsSL -o /tmp/pam_radius.tgz https://github.com/FreeRADIUS/pam_radius/archive/refs/tags/${PAM_RADIUS_TAG}.tar.gz && \
    echo "$PAM_RADIUS_SHA256  /tmp/pam_radius.tgz" | sha256sum -c - && tar -xzf /tmp/pam_radius.tgz && \
    cd pam_radius-release_* && cp /usr/share/automake-*/config.guess /usr/share/automake-*/config.sub . && \
    ./configure && make && \
    install -D -m 755 "$(find . -name pam_radius_auth.so | head -1)" /out/pam_radius_auth.so

FROM ${FRR_IMAGE}
RUN apk add --no-cache lldpd tcpdump iperf3 jq iputils nftables conntrack-tools \
    openssh-server openssh-server-pam openssh-sftp-server linux-pam net-snmp chrony
# Linux-PAM on Alpine 3.22 loads its modules from /usr/lib/security, not /lib/security as on 3.20 (#2792)
COPY --from=pam-radius /out/pam_radius_auth.so /usr/lib/security/pam_radius_auth.so
# Telemetry exporters for the automation labs (auto-telemetry-frr), not started by default:
# node_exporter (Linux interface counters) and frr_exporter (FRR's protocol state), both scraped by
# Prometheus. frr_exporter is the upstream release binary, checked against the release's sha256sums.txt.
ARG FRR_EXPORTER_VERSION=1.12.0
ARG TARGETARCH
RUN apk add --no-cache prometheus-node-exporter=1.9.1-r2 && apk add --no-cache --virtual .fetch curl && \
    case "${TARGETARCH:-$(apk --print-arch)}" in \
      amd64|x86_64) arch=amd64; sum=5279e275ec23e32902dd5c2cfac0c3ebf2f5673184bab367151dacf740888428 ;; \
      arm64|aarch64) arch=arm64; sum=aad52c19e759ce85d7f3bc490eba630a49d91e48dab23f9066cc665de11402c9 ;; \
      *) echo "no frr_exporter build for this architecture" >&2; exit 1 ;; \
    esac && \
    f=frr_exporter-${FRR_EXPORTER_VERSION}.linux-$arch.tar.gz && \
    curl -fsSL -o /tmp/$f https://github.com/tynany/frr_exporter/releases/download/v${FRR_EXPORTER_VERSION}/$f && \
    echo "$sum  /tmp/$f" | sha256sum -c - && \
    tar -xzf /tmp/$f -C /tmp && install -m 755 /tmp/frr_exporter-*/frr_exporter /usr/local/bin/frr_exporter && \
    rm -rf /tmp/frr_exporter* && apk del .fetch
COPY pyite-start.sh pyite-links.sh pyite-evpn-mh.sh pyite-ifindex.sh pyite-rp-nht.sh /usr/lib/frr/
# the daemons file every node starts from: pyite-start.sh trims it to PYITE_FRR_DAEMONS (committed topologies);
# labs rendered by labctl bind their own over /etc/frr/daemons
COPY daemons /usr/lib/frr/pyite-daemons.base
# Cloud networking: the cloudsync node agent (stdlib Python; identical to images/auto/cloudsync/pyite-cloudsync-agent)
COPY pyite-cloudsync-agent /usr/local/bin/pyite-cloudsync-agent
RUN chmod 755 /usr/local/bin/pyite-cloudsync-agent
RUN chmod +x /usr/lib/frr/pyite-start.sh /usr/lib/frr/pyite-links.sh /usr/lib/frr/pyite-evpn-mh.sh && \
    echo 'service integrated-vtysh-config' > /etc/frr/vtysh.conf
# dnsmasq: a DHCP server on the big Internet lab's BNGs (big-the-internet), started only by that lab's init scripts.
RUN apk add --no-cache dnsmasq
# strongSwan (IKEv2 IPsec with swanctl, through the kernel's XFRM framework) and `wg` (WireGuard) for the WAN
# and VPN labs (21-wan-vpn), not started by default: a lab's init script starts charon. nhrpd (DMVPN-style
# labs) asks charon for IPsec over its VICI socket.
RUN apk add --no-cache strongswan=5.9.14-r1 wireguard-tools-wg=1.0.20250521-r0
# iptables/ip6tables for fault drills that drop or reject packets by rule (Q77): until now drills only had tc.
RUN apk add --no-cache iptables ip6tables
# softflowd for the observability flow labs (obs-flows), not started by default: it reads a router's interfaces
# with libpcap and exports NetFlow v9 or IPFIX to a collector (nfcapd in pyite/host). Trial T3: its byte counts
# matched iperf3's within 0.12%, and it is 152 KiB against pmacct's 9 MiB with database libraries (#1517).
RUN apk add --no-cache softflowd=1.1.0-r0
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["/usr/lib/frr/pyite-start.sh"]
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
