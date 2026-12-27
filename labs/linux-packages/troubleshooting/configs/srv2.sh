# srv2: a Debian server with no network of its own. It installs from a mirror copied onto its disk, in /srv/mirror.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'srv2\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tsrv2.lab.example srv2\n' > /etc/hosts
grep -q '^Enabled:' /etc/apt/sources.list.d/debian.sources || sed -i '/^Types:/a Enabled: no' /etc/apt/sources.list.d/debian.sources
arch=$(dpkg --print-architecture)
# the mirror copy: a flat repository, signed with the company's key
export GNUPGHOME=/root/.gnupg; mkdir -p -m 700 $GNUPGHOME
gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "Lab company archive <archive@lab.example>" ed25519 sign never 2>/dev/null
mkdir -p /srv/mirror /etc/apt/keyrings && cp /opt/pyite/pkg/debian/*.deb /srv/mirror/
( cd /srv/mirror && apt-ftparchive packages . > Packages && apt-ftparchive release . > Release &&
  gpg --batch --yes -u "Lab company archive" --clearsign -o InRelease Release )
gpg --export "Lab company archive" > /etc/apt/keyrings/company-archive.gpg
printf '# the company mirror, copied to this disk\nTypes: deb\nURIs: file:/srv/mirror\nSuites: ./\nSigned-By: /etc/apt/keyrings/company-archive.gpg\n' > /etc/apt/sources.list.d/company.sources
apt-get update >/dev/null 2>&1
# ticket 2: the Acme agent, installed from a file someone was sent
dpkg --purge tree >/dev/null 2>&1
d=/root/.acme-agent; mkdir -p $d/DEBIAN $d/usr/bin
printf 'Package: acme-agent\nVersion: 1.4\nArchitecture: all\nMaintainer: Acme Support <support@acme.example>\nDepends: tree\nSection: admin\nPriority: optional\nDescription: Acme inventory agent\n' > $d/DEBIAN/control
printf '#!/bin/sh\necho "acme-agent 1.4: inventory of /etc"; tree -L 1 /etc | tail -1\n' > $d/usr/bin/acme-agent
chmod 755 $d/usr/bin/acme-agent
dpkg-deb --build --root-owner-group $d /root/acme-agent_1.4_all.deb >/dev/null && rm -rf $d
dpkg -i /root/acme-agent_1.4_all.deb >/dev/null 2>&1
# the image ships jq for other labs; without this, the system's own libjq would hide ticket 3 (Gitea #1187)
dpkg -r jq libjq1 libonig5 >/dev/null 2>&1
# ticket 3: Acme's query tool, installed by hand under /opt with its own libraries
x=/root/.acme-x; rm -rf $x; for p in jq libjq1 libonig5; do dpkg-deb -x /opt/pyite/pkg/debian/${p}_*.deb $x; done
mkdir -p /opt/acme/bin /opt/acme/lib
cp $x/usr/bin/jq /opt/acme/bin/acme-query
find $x/usr/lib \( -type f -o -type l \) -name 'lib*.so.*' -exec cp -P {} /opt/acme/lib/ \;
rm -rf $x
echo /opt/acme/lib64 > /etc/ld.so.conf.d/acme.conf
ldconfig
