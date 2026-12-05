# PYITE client/server node: a small multi-arch box for generating and receiving test traffic.
#   - listens on the TCP/UDP ports in $NF_LISTEN (default: 22,80,443 tcp + 53 udp) so ACL tests have targets
#   - iperf3 server, HTTP server, lldpd
#   - `nf-srv6` to act as an SRv6 source (H.Encaps with a SID list) and endpoint (End.DT4/DT6/DX4)
#   - `nf-traffic` for pings, web/DNS/iperf flows, port probes and a background "client mix"
#   - `stayrtr` (RPKI-to-router server, for origin validation labs), `gnmic` (gNMI client, for telemetry labs),
#     `iperf` 2 (multicast send/receive; iperf3 has no multicast), `ndisc6` (rdisc6/ndisc6 for IPv6 ND)
#     `dnsmasq` (DHCP), `nsd` (authoritative DNS) and `unbound` (recursive DNS) for the basics labs;
#     none of them is started by default
FROM rpki/stayrtr@sha256:b2d5a73be582fffcebbb3154ffaaea0329a1c3f93d079d5a34c6d374b66b9d18 AS stayrtr
FROM ghcr.io/openconfig/gnmic:0.49.0 AS gnmic
FROM alpine:3.20
COPY --from=stayrtr /stayrtr /usr/local/bin/stayrtr
COPY --from=gnmic /app/gnmic /usr/local/bin/gnmic
RUN apk add --no-cache bash iproute2 iputils traceroute mtr iperf3 iperf curl tcpdump bind-tools \
    socat lldpd jq ethtool python3 py3-pip tini ndisc6 dnsmasq nsd unbound \
    nftables conntrack-tools openssh-client freeradius freeradius-utils net-snmp-tools net-snmp chrony && \
    pip install --no-cache-dir --break-system-packages scapy
# linuxptp (ptp4l, pmc) for the PTP lab: only Alpine's testing repository has it, so it is pinned
RUN apk add --no-cache --repository https://dl-cdn.alpinelinux.org/alpine/edge/testing linuxptp=4.4-r0
# Telemetry collectors for the automation labs (auto-telemetry-frr), not started by default:
# Prometheus (scrapes exporters on a fixed interval) and pmacct's pmbmpd (a BGP Monitoring Protocol,
# BMP, collector that logs what a router streams to it as JSON).
RUN apk add --no-cache prometheus=2.52.0-r4 pmacct=1.7.8-r1
# PostgreSQL 16 for the big labs (big-three-data-centers): a primary in one data center streams its WAL to a
# standby in another, so the inter-DC flows carry a real database's replication. Not started by default.
RUN apk add --no-cache postgresql16 postgresql16-client
# nginx and openssl for the big Internet lab's CDN caches (big-the-internet): TLS for the anycast address,
# a cache in front of the origin. Not started by default.
RUN apk add --no-cache nginx openssl
COPY nf-traffic nf-services nf-links nf-srv6 /usr/local/bin/
RUN chmod +x /usr/local/bin/nf-*
ENV NF_LISTEN="tcp:22,tcp:80,tcp:443,udp:53"
# tini as PID 1 reaps processes orphaned when a test is stopped
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["/usr/local/bin/nf-services"]
