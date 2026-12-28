# repo1: the company's package mirror. The site has no Internet, so repo1 serves the Debian packages its
# servers may install, over HTTP, as two signed APT repositories: the company's own (Debian packages and the
# company's tools) and, as a stand-in for a software vendor's, Acme's. Each is signed with its own key.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'repo1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\trepo1.lab.example repo1\n192.168.28.10\tsrv1.lab.example srv1\n' > /etc/hosts
ip link set eth1 mtu 1500
ip addr add 192.168.28.1/24 dev eth1
arch=$(dpkg --print-architecture)

# build a binary package from a directory tree (deb-control(5)): pkg NAME VERSION DEPENDS DESCRIPTION
build=/root/build; mkdir -p $build
pkg() {
  d=$build/$1; mkdir -p $d/DEBIAN
  printf 'Package: %s\nVersion: %s\nArchitecture: all\nMaintainer: Lab Operations <ops@lab.example>\n' "$1" "$2" > $d/DEBIAN/control
  [ -n "$3" ] && printf 'Depends: %s\n' "$3" >> $d/DEBIAN/control
  printf 'Section: admin\nPriority: optional\nDescription: %s\n' "$4" >> $d/DEBIAN/control
  [ -d $d/etc ] && (cd $d && find etc -type f | sed 's|^|/|') > $d/DEBIAN/conffiles
  dpkg-deb --build --root-owner-group $d $build/${1}_${2}_all.deb >/dev/null
}
# acme-report: the company's report tool. It needs jq, and keeps its settings in a configuration file.
mkdir -p $build/acme-report/usr/bin $build/acme-report/etc
printf 'title="Daily report"\n' > $build/acme-report/etc/acme-report.conf
cat > $build/acme-report/usr/bin/acme-report <<'SH'
#!/bin/sh
# prints this host's report as JSON
. /etc/acme-report.conf
jq -n --arg host "$(hostname)" --arg title "$title" '{host: $host, title: $title, status: "ok"}'
SH
chmod 755 $build/acme-report/usr/bin/acme-report
pkg acme-report 1.0 jq "company report tool"
# acme-monitor: Acme's monitoring agent, from the vendor's own repository
mkdir -p $build/acme-monitor/usr/bin
printf '#!/bin/sh\necho "acme-monitor 2.1: all checks green"\n' > $build/acme-monitor/usr/bin/acme-monitor
chmod 755 $build/acme-monitor/usr/bin/acme-monitor
pkg acme-monitor 2.1 "" "Acme monitoring agent"

# one signed repository per key: repo DIR SUITE KEY-NAME LABEL DEB...
export GNUPGHOME=/root/.gnupg; mkdir -p -m 700 $GNUPGHOME
repo() {
  dir=/srv/repo/$1; suite=$2; uid=$3; label=$4; shift 4
  gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "$uid" ed25519 sign never 2>/dev/null
  mkdir -p $dir/pool/main $dir/dists/$suite/main/binary-$arch
  cp "$@" $dir/pool/main/
  ( cd $dir
    apt-ftparchive packages pool > dists/$suite/main/binary-$arch/Packages
    gzip -9kf dists/$suite/main/binary-$arch/Packages
    apt-ftparchive -o APT::FTPArchive::Release::Origin="$label" -o APT::FTPArchive::Release::Label="$label" \
      -o APT::FTPArchive::Release::Suite=$suite -o APT::FTPArchive::Release::Codename=$suite \
      -o APT::FTPArchive::Release::Architectures=$arch -o APT::FTPArchive::Release::Components=main \
      release dists/$suite > dists/$suite/Release.tmp && mv dists/$suite/Release.tmp dists/$suite/Release
    gpg --batch --yes -u "$uid" --clearsign -o dists/$suite/InRelease dists/$suite/Release
    gpg --batch --yes -u "$uid" -abs -o dists/$suite/Release.gpg dists/$suite/Release )
}
repo debian company "Lab company archive <archive@lab.example>" "Lab company" \
  /opt/pyite/pkg/debian/*.deb $build/acme-report_1.0_all.deb
gpg --armor --export "Lab company archive" > /srv/repo/debian/company-archive.asc
repo acme stable "Acme Software archive <archive@acme.example>" "Acme" $build/acme-monitor_2.1_all.deb
gpg --armor --export "Acme Software archive" > /srv/repo/acme/acme-archive.asc

# serve /srv/repo over HTTP, with directory listings so people can look around
cat > /etc/nginx/sites-available/default <<'CONF'
server {
    listen 80 default_server;
    root /srv/repo;
    autoindex on;
}
CONF
systemctl enable --now nginx.service 2>/dev/null
