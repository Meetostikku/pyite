# srv1: a Debian server where a vendor installed its query tool by hand, under /opt, outside the package manager.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft flush ruleset
printf 'srv1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tsrv1.lab.example srv1\n' > /etc/hosts
# Acme's query tool is jq under another name; its two libraries come with it, in /opt/acme/lib.
# The vendor copied the library files only, not the short soname links next to them.
x=/root/.acme-x; rm -rf $x; for p in jq libjq1 libonig5; do dpkg-deb -x /opt/pyite/pkg/debian/${p}_*.deb $x; done
mkdir -p /opt/acme/bin /opt/acme/lib
cp $x/usr/bin/jq /opt/acme/bin/acme-query
find $x/usr/lib -type f -name 'lib*.so.*' -exec cp {} /opt/acme/lib/ \;
# the beta of the next version: its own copy of the libraries, for testing next to the release
mkdir -p /opt/acme-beta/bin /opt/acme-beta/lib
cp $x/usr/bin/jq /opt/acme-beta/bin/acme-query
find $x/usr/lib \( -type f -o -type l \) -name 'lib*.so.*' -exec cp -P {} /opt/acme-beta/lib/ \;
rm -rf $x
# the image ships jq for other labs; this lab starts without it, as its workbook says, so only the vendor's copy in /opt can provide libjq (Gitea #1187)
dpkg -r jq libjq1 libonig5 >/dev/null 2>&1
mkdir -p /root/answers
