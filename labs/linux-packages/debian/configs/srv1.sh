# srv1: the server you administer. The site has no Internet: Debian's own servers are switched off in
# /etc/apt/sources.list.d/debian.sources, and the company mirror repo1 is configured instead.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'srv1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tsrv1.lab.example srv1\n192.168.28.1\trepo1.lab.example repo1\n' > /etc/hosts
ip link set eth1 mtu 1500
ip addr add 192.168.28.10/24 dev eth1
# Debian's servers: kept, but disabled (sources.list(5), "Enabled")
grep -q '^Enabled:' /etc/apt/sources.list.d/debian.sources || sed -i '/^Types:/a Enabled: no' /etc/apt/sources.list.d/debian.sources
# the company mirror, signed with the company's key
mkdir -p /etc/apt/keyrings
for i in $(seq 60); do curl -fsS -o /etc/apt/keyrings/company-archive.asc http://repo1.lab.example/debian/company-archive.asc && break; sleep 1; done
cat > /etc/apt/sources.list.d/company.sources <<'SRC'
# the company mirror on repo1: Debian packages approved for our servers, and our own tools
Types: deb
URIs: http://repo1.lab.example/debian
Suites: company
Components: main
Signed-By: /etc/apt/keyrings/company-archive.asc
SRC
rm -rf /var/lib/apt/lists/* 2>/dev/null
# the image ships jq for other labs; these labs start without it, as their workbooks say (Gitea #1187)
dpkg -r jq libjq1 libonig5 >/dev/null 2>&1
# hello came with the template; someone has since overwritten its program file (pkg-debian-dpkg)
dpkg -i /opt/pyite/pkg/debian/hello_*.deb >/dev/null 2>&1
printf '#!/bin/sh\necho "this is not hello"\n' > /usr/bin/hello
# a package a supplier sent by mail, not in any repository (pkg-debian-dpkg)
dpkg --purge tree >/dev/null 2>&1   # not on this server yet: the supplier's package needs it
d=/root/acme-agent-src; mkdir -p $d/DEBIAN $d/usr/bin
printf 'Package: acme-agent\nVersion: 1.4\nArchitecture: all\nMaintainer: Acme Support <support@acme.example>\nDepends: tree\nSection: admin\nPriority: optional\nDescription: Acme inventory agent\n' > $d/DEBIAN/control
printf '#!/bin/sh\necho "acme-agent 1.4: inventory of /etc"; tree -L 1 /etc | tail -1\n' > $d/usr/bin/acme-agent
chmod 755 $d/usr/bin/acme-agent
dpkg-deb --build --root-owner-group $d /root/acme-agent_1.4_all.deb >/dev/null && rm -rf $d
# a package you build yourself, for a local repository (pkg-debian-repositories)
d=/root/acme-backup-src; mkdir -p $d/DEBIAN $d/usr/sbin
printf 'Package: acme-backup\nVersion: 0.9\nArchitecture: all\nMaintainer: Lab Operations <ops@lab.example>\nSection: admin\nPriority: optional\nDescription: nightly backup script\n' > $d/DEBIAN/control
printf '#!/bin/sh\necho "acme-backup 0.9: would back up /etc now"\n' > $d/usr/sbin/acme-backup
chmod 755 $d/usr/sbin/acme-backup
mkdir -p /root/build && dpkg-deb --build --root-owner-group $d /root/build/acme-backup_0.9_all.deb >/dev/null && rm -rf $d
mkdir -p /root/answers
