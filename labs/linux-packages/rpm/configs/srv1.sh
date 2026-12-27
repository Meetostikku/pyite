# srv1: the server you administer, on AlmaLinux. The site has no Internet: AlmaLinux's own repositories are
# switched off, and the company mirror repo1 is configured instead.
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft delete table ip nat 2>/dev/null
printf 'srv1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tsrv1.lab.example srv1\n192.168.29.1\trepo1.lab.example repo1\n' > /etc/hosts
ip link set eth1 mtu 1500
ip addr add 192.168.29.10/24 dev eth1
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
# AlmaLinux's repositories: kept, but disabled (dnf.conf(5), "enabled")
sed -i 's/^enabled=1/enabled=0/' /etc/yum.repos.d/almalinux-*.repo
cat > /etc/yum.repos.d/company.repo <<'REPO'
# the company mirror on repo1: AlmaLinux packages approved for our servers, and our own tools
[company]
name=Company mirror (AlmaLinux 10 and company tools)
baseurl=http://repo1.lab.example/el10
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux-10
       http://repo1.lab.example/el10/RPM-GPG-KEY-company
REPO
dnf clean all >/dev/null 2>&1
# the image ships jq for other labs; these labs start without it, as their workbooks say (Gitea #1184)
rpm -e jq oniguruma >/dev/null 2>&1
# tree came with the template; someone has since overwritten its program file (pkg-rpm-rpm)
rpm -i --nosignature /opt/pyite/pkg/el/tree-*.rpm 2>/dev/null
printf '#!/bin/sh\necho "this is not tree"\n' > /usr/bin/tree
# a package a supplier sent by mail, not in any repository (pkg-rpm-rpm)
f=$(rpmpkg acme-agent 1.4 jq "Acme inventory agent" /usr/bin/acme-agent '#!/bin/sh
echo "acme-agent 1.4: $(jq -n "\"inventory of /etc\"")"') && cp $f /root/
# a package you build yourself, for a local repository (pkg-rpm-repositories)
mkdir -p /root/build
f=$(rpmpkg acme-backup 0.9 "" "nightly backup script" /usr/sbin/acme-backup '#!/bin/sh
echo "acme-backup 0.9: would back up /etc now"') && cp $f /root/build/
rm -rf /root/rpmbuild
mkdir -p /root/answers
