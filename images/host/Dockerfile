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
# Infrastructure as code for the automation labs (auto-iac), not started by default: Ansible (ansible-core),
# OpenTofu (the open-source fork of Terraform, same HCL language) and BIND (named, a DNS server that takes
# RFC 2136 dynamic updates, which is the API OpenTofu's DNS provider drives). The one OpenTofu provider
# the labs use is mirrored into OpenTofu's implicit local mirror, so `tofu init` works offline.
RUN apk add --no-cache ansible-core=2.17.0-r0 opentofu=1.7.2-r2 bind=9.18.49-r0 && \
    mkdir -p /tmp/tofu-mirror && cd /tmp/tofu-mirror && \
    printf 'terraform {\n  required_providers {\n    dns = { source = "hashicorp/dns", version = "3.6.2" }\n  }\n}\n' > main.tf && \
    tofu providers mirror /usr/share/terraform/plugins && cd / && rm -rf /tmp/tofu-mirror
# Grafana and Alertmanager for the observability series (auto-observability-*), not started by default;
# Prometheus is above. Baked in so the labs work offline.
RUN apk add --no-cache 'grafana~11.0' 'alertmanager~0.27'
# HAProxy for the cloud load-balancer lab (platform-cloud-vpc-load-balancers), not started by default: a layer 7
# proxy with active HTTP health checks (nginx, above, has only passive ones).
RUN apk add --no-cache haproxy=2.8.22-r0
# Network security labs (labs/22-security), not started by default: hostapd (its wired driver is the
# 802.1X authenticator on a switch port), wpa_supplicant (the wired 802.1X client), freeradius-eap (the
# EAP module FreeRADIUS needs for PEAP), Suricata (an intrusion detection system on a mirrored port) and
# rsyslog (a syslog relay and central collector).
RUN apk add --no-cache hostapd=2.10-r6 wpa_supplicant=2.10-r11 freeradius-eap=3.0.27-r0 \
    suricata=7.0.7-r0 rsyslog=8.2404.0-r0
COPY nf-traffic nf-services nf-links nf-srv6 /usr/local/bin/
RUN chmod +x /usr/local/bin/nf-*
ENV NF_LISTEN="tcp:22,tcp:80,tcp:443,udp:53"
# tini as PID 1 reaps processes orphaned when a test is stopped
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["/usr/local/bin/nf-services"]
