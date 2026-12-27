# pyite/frr-snmp (#1456): pyite/frr plus FRR's own AgentX SNMP modules, for the Observability labs that read
# OSPF-MIB, BGP4-MIB and IP-FORWARD-MIB from a router (obs-snmp). pyite/frr stays upstream FRR; only labs of
# kind frr-snmp (images.yaml) use this image.
#
# The FRR image's package is built without --enable-snmp (FRR's alpine/APKBUILD.in), so the modules are
# missing. This builds them from the same FRR release, with the APKBUILD's configure flags plus
# --enable-snmp=agentx and the version string the image's own build gives (docker/alpine/Dockerfile:
# --enable-numeric-version --with-pkg-extra-version=_git), and copies only the modules and libfrrsnmp into
# pyite/frr. Trial T10 (Dec 23): `show modules` lists them, BGP4-MIB and OSPF-MIB walk through snmpd, and a
# bgpBackwardTransition trap reaches snmptrapd. Built by scripts/install.sh after pyite/frr.
#
# On an FRR bump: FRR_IMAGE must be images/frr's (labctl/tests/test_images.py checks), then pin the new
# release's source tarball and sha256 here, and check the APKBUILD's configure flags.
ARG FRR_IMAGE=quay.io/frrouting/frr@sha256:97a281a1473cae1f762ceab87cbcc53a2e102053877421e8b4606422aae45442

FROM ${FRR_IMAGE} AS snmp-build
# FRR 10.4.1 (the image's frr-10.4.1_git package), GPL-2.0-or-later
ARG FRR_TAG=frr-10.4.1 FRR_SHA256=8e4003eaba168626c5ea7a6735f2c85c87b04214e6f8c8f2715b21f8ae40970b
# build-time only (Alpine 3.20, which gets no more updates); libyang-dev is already in the FRR image
RUN apk add --no-cache build-base autoconf automake libtool bison flex gawk perl pkgconf python3-dev \
    linux-headers bsd-compat-headers c-ares-dev json-c-dev readline-dev libcap-dev net-snmp-dev rtrlib-dev \
    protobuf-c-dev protobuf-c-compiler lua5.3-dev pcre2-dev elfutils-dev texinfo ncurses-dev curl
RUN curl -fsSL -o /tmp/frr.tgz https://github.com/FRRouting/frr/archive/refs/tags/${FRR_TAG}.tar.gz && \
    echo "$FRR_SHA256  /tmp/frr.tgz" | sha256sum -c - && tar -xzf /tmp/frr.tgz -C /tmp && cd /tmp/frr-${FRR_TAG} && \
    ./bootstrap.sh >/dev/null && \
    ./configure --prefix=/usr --sysconfdir=/etc --localstatedir=/var --sbindir=/usr/lib/frr --libdir=/usr/lib \
      --enable-rpki --enable-vtysh --enable-multipath=64 --enable-vty-group=frrvty --enable-user=frr \
      --enable-group=frr --enable-pcre2posix --enable-scripting --enable-numeric-version \
      --with-pkg-extra-version=_git --enable-snmp=agentx >/tmp/configure.log && \
    make -j"$(nproc)" lib/libfrrsnmp.la zebra/zebra_snmp.la ospfd/ospfd_snmp.la ospf6d/ospf6d_snmp.la \
      bgpd/bgpd_snmp.la isisd/isisd_snmp.la ldpd/ldpd_snmp.la >/tmp/make.log 2>&1 || { tail -40 /tmp/make.log; exit 1; } && \
    mkdir -p /out/lib /out/modules && cp -a lib/.libs/libfrrsnmp.so* /out/lib/ && \
    for d in zebra ospfd ospf6d bgpd isisd ldpd; do install -m 755 $d/.libs/${d}_snmp.so /out/modules/; done

FROM pyite/frr:latest
COPY --from=snmp-build /out/lib/ /usr/lib/
COPY --from=snmp-build /out/modules/ /usr/lib/frr/modules/
# every daemon that has a module loads it (-M snmp); it stays idle until the router's config says `agentx`.
# The base file is what pyite-start.sh trims to the lab's daemons; /etc/frr/daemons for labs that bind none.
RUN for d in zebra ospfd ospf6d bgpd isisd ldpd; do \
      sed -i -E "s/^(${d}_options=\".*)\"$/\1 -M snmp\"/" /usr/lib/frr/pyite-daemons.base; done && \
    grep -c -- '-M snmp' /usr/lib/frr/pyite-daemons.base | grep -qx 6 && \
    cp /usr/lib/frr/pyite-daemons.base /etc/frr/daemons && \
    for d in zebra ospfd ospf6d bgpd isisd ldpd; do test -f /usr/lib/frr/modules/${d}_snmp.so; done
# the last step: the installed packages must match lock.txt (images/pins/pyite-lockcheck); the same packages as
# pyite/frr's, since this adds none (regenerate both together: scripts/dev/image-locks.sh)
RUN --mount=type=bind,from=pins,source=pyite-lockcheck,target=/tmp/pyite-lockcheck \
    --mount=type=bind,source=lock.txt,target=/tmp/lock.txt sh /tmp/pyite-lockcheck /tmp/lock.txt
