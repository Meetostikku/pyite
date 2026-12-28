# pyite/sse: the point-of-presence image of the SD-WAN and SASE area's security service edge module (labs/sase-sse):
# a web gateway, a malware scanner, a firewall, zero trust network access (ZTNA) two ways. One image for every
# Debian node of those labs, so a proxy, a connector and a laptop differ only in what the lab's init script starts.
# Every service is installed disabled: a lab enables what it needs.
#   - everything pyite/linux has (systemd as process 1, nf-links, pyite-init, nftables, conntrack, nginx, tcpdump,
#     openssl, man pages): a lab node uses it as a pyite/linux node (group: host, exec: [pyite-init],
#     configs/<node>.sh bound to /pyite-init.sh)
#   - sse-pop web-gateway, categories-tls: Squid built with OpenSSL (squid-openssl: peek, splice and bump, and
#     security_file_certgen for the certificates it makes)
#   - sse-pop malware-scan: the c-icap ICAP server (RFC 3507) with its virus_scan service on libclamav, and ClamAV's
#     command-line scanner. The only signature is the EICAR test file's (/var/lib/clamav/pyite-eicar.hsb, its
#     SHA-256 and size): no virus database is in the image and none is ever downloaded. Debian's clamav needs
#     clamav-freshclam installed (or a clamav-data that Debian 13 doesn't ship), so freshclam is installed and masked:
#     it never runs. The labs show the mechanism, not protection (sse-reading-web-gateway says so).
#   - sse-pop fwaas, two-pops, pop-outage: wireguard-tools (the branch's tunnel to the PoP's firewall)
#   - sse-pop ztna: OpenZiti 2.0.9 (one `ziti` binary: controller, edge router, tunneler), the upstream release
#   - sse-pop ztna-proxy: Pomerium 0.34.4 (an identity-aware proxy), the upstream release, and pyite-sso-walk (a
#     scripted browser, pyite/ident's with https pages added) for the home laptop's sign-in
# Built by scripts/install.sh after pyite/linux.
#
# Inputs, each pinned:
#   - FROM pyite/linux:latest, the local image install.sh builds just before this one (itself pinned by digest and
#     DEBIAN_SNAPSHOT, with its own lock)
#   - Debian's packages from snapshot.debian.org at DEBIAN_SNAPSHOT, the same time as images/linux/Dockerfile (keep
#     the two equal); lock.txt lists every package and the last step checks it
#   - the OpenZiti and Pomerium release archives, checked against the SHA-256 sums their releases publish
#     (checksums.sha256.txt, pomerium_checksums.txt), per architecture; their versions go into /opt/pyite/binaries.txt,
#     which lock.txt's "# bin" section checks
# No internet at runtime: nothing here phones home in a lab (OpenZiti's enrollment uses the lab controller's own
# PKI; Pomerium runs from a lab file with no Pomerium Zero token), and lab nodes have no route out of the lab.
ARG DEBIAN_SNAPSHOT=20261217T050000Z
FROM pyite/linux:latest
ARG DEBIAN_SNAPSHOT
RUN cp /etc/apt/sources.list.d/debian.sources /etc/apt/debian.sources.pyite && \
    sed -i -e "s|^URIs: http://deb.debian.org/debian-security\$|URIs: http://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT|" \
      -e "s|^URIs: http://deb.debian.org/debian\$|URIs: http://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT|" \
      /etc/apt/sources.list.d/debian.sources && \
    grep -c "^URIs: http://snapshot.debian.org/archive/" /etc/apt/sources.list.d/debian.sources | grep -qx 2 && \
    echo 'Acquire::Check-Valid-Until "false";' > /etc/apt/apt.conf.d/99pyite-snapshot

# sse-pop: Squid (OpenSSL build), c-icap with its virus_scan module, ClamAV, WireGuard's tools. Squid's package
# enables squid.service: disabled, as every service here. freshclam: masked (see above), and the database directory
# holds only the EICAR test signature: SHA-256:size:name, the .hsb format of ClamAV's signature documentation.
RUN apt-get update && apt-get install -y --no-install-recommends \
      squid-openssl c-icap libc-icap-mod-virus-scan clamav clamav-freshclam wireguard-tools && \
    systemctl disable squid.service c-icap.service && \
    systemctl mask clamav-freshclam.service clamav-freshclam-once.service clamav-freshclam-once.timer && \
    rm -rf /var/lib/clamav/* && \
    echo '275a021bbfb6489e54d471899f7db9d1663fc695ec2fe2a2c4538aabf651fd0f:68:Pyite.Test.EICAR' \
      > /var/lib/clamav/pyite-eicar.hsb && chown -R clamav:clamav /var/lib/clamav && \
    rm -rf /var/lib/apt/lists/*

# sse-pop ztna and sse-ztna-proxy: the OpenZiti and Pomerium release binaries, with their licenses (Apache-2.0).
ARG ZITI=2.0.9 \
    ZITI_AMD64=630b08e9ae6a3d0e2d95397983fd53794edc4b1f413efbcd03b50869f1fd3c7c \
    ZITI_ARM64=cf25f187320ee0d2c30f210c73c69e3b9d8b16ca9f4d58bf383b817afe1d15d1
ARG POMERIUM=0.34.4 \
    POMERIUM_AMD64=df3e0b7ded6218cdd2dc8826e032c6db053a9834eb51203a2a34c2a3e1607f55 \
    POMERIUM_ARM64=848acf57712ce437a5c92e727d4f4e316223f264d0b18986558cf6982b9289cc
RUN arch=$(dpkg --print-architecture) && \
    case "$arch" in \
      amd64) zs=$ZITI_AMD64; ps=$POMERIUM_AMD64 ;; \
      arm64) zs=$ZITI_ARM64; ps=$POMERIUM_ARM64 ;; \
      *) echo "no OpenZiti or Pomerium build for $arch" >&2; exit 1 ;; \
    esac && cd /tmp && \
    curl -fsSL -o ziti.tgz https://github.com/openziti/ziti/releases/download/v$ZITI/ziti-linux-$arch-$ZITI.tar.gz && \
    curl -fsSL -o pomerium.tgz https://github.com/pomerium/pomerium/releases/download/v$POMERIUM/pomerium-linux-$arch.tar.gz && \
    printf '%s  %s\n' "$zs" ziti.tgz "$ps" pomerium.tgz | sha256sum -c - && \
    mkdir z p && tar -xzf ziti.tgz -C z && tar -xzf pomerium.tgz -C p && \
    install -m 755 z/ziti /usr/local/bin/ziti && install -m 755 p/pomerium /usr/local/bin/pomerium && \
    mkdir -p /usr/share/doc/openziti /usr/share/doc/pomerium && \
    curl -fsSL -o /usr/share/doc/openziti/LICENSE https://raw.githubusercontent.com/openziti/ziti/v$ZITI/LICENSE && \
    cp p/LICENSE /usr/share/doc/pomerium/LICENSE && \
    grep -q 'Apache License' /usr/share/doc/openziti/LICENSE && grep -q 'Apache License' /usr/share/doc/pomerium/LICENSE && \
    rm -rf /tmp/z /tmp/p /tmp/*.tgz && mkdir -p /opt/pyite && \
    for b in "ziti $ZITI" "pomerium $POMERIUM"; do set -- $b; \
      echo "/usr/local/bin/$1 $2 $(sha256sum /usr/local/bin/$1 | cut -d' ' -f1)"; done > /opt/pyite/binaries.txt && \
    ziti version | grep -qx "v$ZITI" && pomerium --version 2>&1 | grep -q "$POMERIUM"

# sse-pop ztna-proxy: the home laptop's scripted browser (Python standard library only); signs in through the
# identity-aware proxy as a browser would and prints every redirect
COPY --chmod=755 pyite-sso-walk /usr/local/bin/pyite-sso-walk

# Same rules as pyite/linux, run again after this image's packages: vendor sysctl files keep only their net.* keys
# (a lab container shares the VM's kernel), and no SSH host keys or machine ID in the image.
RUN for f in /usr/lib/sysctl.d/*.conf; do \
      n=$(basename "$f"); [ -f "/etc/sysctl.d/$n" ] && continue; \
      { echo "# pyite: only the net.* lines of $f; the other keys are the VM's own (images/linux/Dockerfile)"; \
        grep -E '^[[:space:]]*-?net[.]' "$f" || true; } > "/etc/sysctl.d/$n"; \
    done; \
    : > /etc/machine-id && rm -f /etc/ssh/ssh_host_*_key /etc/ssh/ssh_host_*_key.pub

# the last steps: Debian's own sources file back, and the installed packages must match lock.txt
RUN mv /etc/apt/debian.sources.pyite /etc/apt/sources.list.d/debian.sources && rm /etc/apt/apt.conf.d/99pyite-snapshot
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
STOPSIGNAL SIGRTMIN+3
CMD ["/sbin/init"]
