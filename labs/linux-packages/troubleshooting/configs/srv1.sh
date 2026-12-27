# srv1: an AlmaLinux server that installs from the company mirror on repo1 (ticket 1).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
nft delete table ip nat 2>/dev/null
printf 'srv1\n' > /etc/hostname
printf '127.0.0.1\tlocalhost\n127.0.1.1\tsrv1.lab.example srv1\n192.168.29.1\trepo1.lab.example repo1\n' > /etc/hosts
ip link set eth1 mtu 1500
ip addr add 192.168.29.10/24 dev eth1
sed -i 's/^enabled=1/enabled=0/' /etc/yum.repos.d/almalinux-*.repo
cat > /etc/yum.repos.d/company.repo <<'REPO'
# the company mirror on repo1: AlmaLinux packages approved for our servers, and our own tools
[company]
name=Company mirror (AlmaLinux 10 and company tools)
baseurl=http://repo1.lab.example/almalinux/10
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux-10
       http://repo1.lab.example/el10/RPM-GPG-KEY-company
REPO
dnf clean all >/dev/null 2>&1
# the image ships jq for other labs; this lab starts without it, as its tickets say (Gitea #1187)
rpm -e jq oniguruma >/dev/null 2>&1
