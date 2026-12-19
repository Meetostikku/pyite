# PYITE client/server node: a small multi-arch box for generating and receiving test traffic.
#   - listens on the TCP/UDP ports in $NF_LISTEN (default: 22,80,443 tcp + 53 udp) so ACL tests have targets
#   - iperf3 server, HTTP server, lldpd
#   - `nf-srv6` to act as an SRv6 source (H.Encaps with a SID list) and endpoint (End.DT4/DT6/DX4)
#   - `nf-traffic` for pings, web/DNS/iperf flows, port probes and a background "client mix"
#   - `stayrtr` (RPKI-to-router server, for origin validation labs), `gnmic` (gNMI client, for telemetry labs),
#     `iperf` 2 (multicast send/receive; iperf3 has no multicast), `ndisc6` (rdisc6/ndisc6 for IPv6 ND)
#     `dnsmasq` (DHCP), `nsd` (authoritative DNS) and `unbound` (recursive DNS) for the basics labs;
#     none of them is started by default
# Every input is pinned to what passed the release's full test run (by digest, version or checksum), and the
# last step checks the installed packages against lock.txt (images/pins/pyite-lockcheck). Alpine 3.20 gets no more
# updates (its support ended in April 2026), so its package versions stay put.
FROM rpki/stayrtr@sha256:b2d5a73be582fffcebbb3154ffaaea0329a1c3f93d079d5a34c6d374b66b9d18 AS stayrtr
# gnmic 0.49.0
FROM ghcr.io/openconfig/gnmic@sha256:4a1d89eec79f876ec5b774638ac7f77b57947576e936d6a8010952d1f66ba3b5 AS gnmic

# linuxptp (ptp4l, pmc, phc2sys...) for the PTP lab. Alpine 3.20 doesn't package it and its testing repository
# changes daily, so it is built here from the 4.4 release source (checked by its sha256), as Alpine's own
# package builds it, into /usr/sbin.
# alpine 3.20 (the multi-architecture index digest)
FROM alpine@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc AS linuxptp
ARG LINUXPTP=4.4 LINUXPTP_SHA256=61757bc0a58d789b8fcbdddf56c88a0230597184a70dcb2ac05b4c6b619f7d5c
RUN apk add --no-cache build-base linux-headers bsd-compat-headers curl && \
    curl -fsSL -o /tmp/linuxptp.tgz https://downloads.nwtime.org/linuxptp/linuxptp-$LINUXPTP.tgz && \
    echo "$LINUXPTP_SHA256  /tmp/linuxptp.tgz" | sha256sum -c - && tar -xzf /tmp/linuxptp.tgz -C /tmp && \
    cd /tmp/linuxptp-$LINUXPTP && make version=$LINUXPTP EXTRA_CFLAGS="-O2 -flto=auto" >/dev/null && \
    make prefix=/usr mandir=/usr/share/man DESTDIR=/out install >/dev/null

# alpine 3.20 (the multi-architecture index digest)
FROM alpine@sha256:d9e853e87e55526f6b2917df91a2115c36dd7c696a35be12163d44e6e2a4b6bc
COPY --from=stayrtr /stayrtr /usr/local/bin/stayrtr
COPY --from=gnmic /app/gnmic /usr/local/bin/gnmic
RUN apk add --no-cache bash iproute2 iputils traceroute mtr iperf3 iperf curl tcpdump bind-tools \
    socat lldpd jq ethtool python3 py3-pip tini ndisc6 dnsmasq nsd unbound \
    nftables conntrack-tools openssh-client freeradius freeradius-utils net-snmp-tools net-snmp chrony && \
    printf 'scapy==2.8.0 --hash=sha256:abf855145ee829a42b2eb28983cd6a0a52b12a31d3f861cb7be36791195ed9aa\n' > /tmp/req.txt && \
    pip install --no-cache-dir --break-system-packages --require-hashes --only-binary :all: -r /tmp/req.txt && rm /tmp/req.txt
COPY --from=linuxptp /out/usr/ /usr/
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
# Network security labs (labs/security), not started by default: hostapd (its wired driver is the
# 802.1X authenticator on a switch port), wpa_supplicant (the wired 802.1X client), freeradius-eap (the
# EAP module FreeRADIUS needs for PEAP), Suricata (an intrusion detection system on a mirrored port) and
# rsyslog (a syslog relay and central collector).
RUN apk add --no-cache hostapd=2.10-r6 wpa_supplicant=2.10-r11 freeradius-eap=3.0.27-r0 \
    suricata=7.0.7-r0 rsyslog=8.2404.0-r0
# 37-cyber-detect-respond (alert triage), not started by default: Loki with its ruler (a log store that alerts
# through Alertmanager, above), Promtail (ships log files to Loki), logcli (queries Loki from a shell), lnav (reads
# raw log files side by side in time order) and ulogd with its JSON output (writes the packets a firewall rule
# logs to NFLOG as one JSON line each). Loki and Promtail have their analytics reporting off in the labs' configs.
RUN apk add --no-cache loki=2.9.4-r7 loki-promtail=2.9.4-r7 loki-logcli=2.9.4-r7 lnav=0.12.2-r0 \
    ulogd=2.0.8-r3 ulogd-json=2.0.8-r3
# cyber-firewalls (firewalls in depth), not started by default: keepalived (VRRP, moves a firewall pair's virtual
# addresses to the backup when the active one fails; conntrackd, above, copies the connection table across),
# vsftpd and lftp (an FTP server and client for the connection-tracking helper part) and tftp-hpa (a TFTP client
# and in.tftpd, the other helper example). nftables, Suricata and ndisc6 are above.
RUN apk add --no-cache keepalived=2.2.8-r0 vsftpd=3.0.5-r2 lftp=4.9.2-r6 tftp-hpa=5.2-r7
# cyber-dns-email (DNS and email security), not started by default: ldns-tools (ldns-signzone signs the lab's root
# zone offline for NSD, ldns-walk walks an NSEC chain) and bind-dnssec-tools (dnssec-keygen, dnssec-verify,
# dnssec-dsfromkey, dnssec-settime beside BIND's dnssec-policy); Postfix (the two mail domains' MTAs) and rspamd
# (SPF, DKIM signing and checking, DMARC and ARC as one Postfix milter, no Redis needed for those; its map updates
# are off in the labs' configs) with rspamc (rspamd-client, shows a message's symbols); Valkey (the open-source
# Redis fork) for the DMARC aggregate reports, which rspamd keeps in Redis-compatible storage; iodine for the DNS
# tunnelling lab. BIND, NSD, Unbound and curl (the SMTP client) are above.
RUN apk add --no-cache ldns-tools=1.8.3-r2 bind-dnssec-tools=9.18.49-r0 postfix=3.9.11-r0 rspamd=3.8.4-r0 \
    rspamd-client=3.8.4-r0 valkey=7.2.13-r0 valkey-cli=7.2.13-r0 iodine=0.8.0-r1
# cyber-web (web applications and TLS), not started by default: Flask and SQLite for the PYITE Shop (ours,
# deliberately weak, never reachable outside the lab), step-ca and step-cli (an offline ACME certificate authority)
# and lego (the ACME client, which talks only to the lab's step-ca). nginx and openssl are above.
RUN apk add --no-cache py3-flask=3.0.3-r0 sqlite=3.45.3-r3 step-certificates=0.25.2-r7 step-cli=0.25.2-r7 lego=4.16.1-r4
# cyber-wireless, not started by default: iw (drives the simulated mac80211_hwsim radios: scan, monitor mode,
# channels), aircrack-ng (reads a captured WPA handshake in the lab) and wireless-regdb (the channel rules).
# hostapd, wpa_supplicant and FreeRADIUS are above.
RUN apk add --no-cache iw=6.9-r0 aircrack-ng=1.7-r3 wireless-regdb=2024.05.08-r0
COPY nf-traffic nf-services nf-links nf-srv6 /usr/local/bin/
RUN chmod +x /usr/local/bin/nf-*
ENV NF_LISTEN="tcp:22,tcp:80,tcp:443,udp:53"
# tini as PID 1 reaps processes orphaned when a test is stopped
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["/usr/local/bin/nf-services"]
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
