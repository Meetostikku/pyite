# repo1: the company's package mirror, on AlmaLinux. The site has no Internet, so repo1 serves the packages
# its servers may install over HTTP: AlmaLinux's own (signed by AlmaLinux) with the company's tools (signed with
# the company's key), and, as a stand-in for a software vendor's, Acme's repository with Acme's key.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft delete table ip nat 2>/dev/null
printf 'repo1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\trepo1.lab.example repo1\n192.168.29.10\tsrv1.lab.example srv1\n' > /etc/hosts
ip link set eth1 mtu 1500
ip addr add 192.168.29.1/24 dev eth1
# build a small noarch RPM from a spec (rpmbuild(8), spec files in rpm's documentation)
#   rpmpkg NAME VERSION REQUIRES SUMMARY PATH-IN-PACKAGE SCRIPT-TEXT [CONFIG-PATH CONFIG-TEXT]
rpmpkg() {
  name=$1 ver=$2 req=$3 sum=$4 path=$5 text=$6 cpath=$7 ctext=$8
  top=/root/rpmbuild; mkdir -p $top/SPECS
  {
    printf 'Name: %s\nVersion: %s\nRelease: 1\nSummary: %s\nLicense: MIT\nBuildArch: noarch\n' "$name" "$ver" "$sum"
    [ -n "$req" ] && printf 'Requires: %s\n' "$req"
    printf '\n%%description\n%s\n\n%%install\nmkdir -p %%{buildroot}%s\n' "$sum" "$(dirname $path)"
    printf "cat > %%{buildroot}%s <<'BODY'\n%s\nBODY\nchmod 755 %%{buildroot}%s\n" "$path" "$text" "$path"
    if [ -n "$cpath" ]; then
      printf "mkdir -p %%{buildroot}%s\ncat > %%{buildroot}%s <<'BODY'\n%s\nBODY\n" "$(dirname $cpath)" "$cpath" "$ctext"
    fi
    printf '\n%%files\n%s\n' "$path"
    [ -n "$cpath" ] && printf '%%config(noreplace) %s\n' "$cpath"
  } > $top/SPECS/$name.spec
  rpmbuild -bb --quiet --define "_topdir $top" $top/SPECS/$name.spec >/dev/null 2>&1
  ls $top/RPMS/noarch/$name-$ver-1.*noarch.rpm
}
export GNUPGHOME=/root/.gnupg; mkdir -p -m 700 $GNUPGHOME
key() { gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key "$1" rsa3072 sign never 2>/dev/null; }
sign() { rpmsign --define "_gpg_name $1" --addsign "$2" >/dev/null 2>&1; }

# the company's repository: AlmaLinux's packages, and acme-report signed with the company's key
key "Lab company archive <archive@lab.example>"
r=/srv/repo/el10; mkdir -p $r/Packages
cp /opt/pyite/pkg/el/*.rpm $r/Packages/
f=$(rpmpkg acme-report 1.0 jq "company report tool" /usr/bin/acme-report '#!/bin/sh
# prints this host'"'"'s report as JSON
. /etc/acme-report.conf
jq -n --arg host "$(hostname)" --arg title "$title" '"'"'{host: $host, title: $title, status: "ok"}'"'"'' \
  /etc/acme-report.conf 'title="Daily report"')
sign "Lab company archive" $f && cp $f $r/Packages/
gpg --armor --export "Lab company archive" > $r/RPM-GPG-KEY-company
createrepo_c -q $r

# Acme's repository, signed with Acme's key
key "Acme Software archive <archive@acme.example>"
r=/srv/repo/acme; mkdir -p $r/Packages
f=$(rpmpkg acme-monitor 2.1 "" "Acme monitoring agent" /usr/bin/acme-monitor '#!/bin/sh
echo "acme-monitor 2.1: all checks green"')
sign "Acme Software archive" $f && cp $f $r/Packages/
gpg --armor --export "Acme Software archive" > $r/RPM-GPG-KEY-acme
createrepo_c -q $r

# serve /srv/repo over HTTP, with directory listings, and open the firewall for it
sed -i 's|^\( *\)root .*/usr/share/nginx/html;|\1root /srv/repo;\n\1autoindex on;|' /etc/nginx/nginx.conf
systemctl enable --now nginx.service 2>/dev/null
for i in $(seq 30); do firewall-cmd -q --state 2>/dev/null && break; sleep 1; done
firewall-cmd -q --permanent --add-service=http && firewall-cmd -q --reload
