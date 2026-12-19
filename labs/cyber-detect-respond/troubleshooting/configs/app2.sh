# app2: the order system's staging server on the server LAN (AlmaLinux 10), a copy of app1 for testing. Its
# own team patches it in its patch window on Friday; until then it keeps the AlmaLinux 10.0 versions it was
# installed with.
ip link set eth1 mtu 1500
ip addr add 192.168.30.12/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.30.1

for f in /etc/yum.repos.d/almalinux-*.repo; do sed -i 's/^enabled=1/enabled=0/' "$f"; done
[ -f /etc/yum.repos.d/site-mirror.repo ] || cat > /etc/yum.repos.d/site-mirror.repo <<'REPO'
[site-mirror]
name=Site mirror (tested AlmaLinux 10 updates)
baseurl=file:///opt/pyite/pkg/37/fixed
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux-10
REPO

mkdir -p /var/lib/pyite
if [ ! -e /var/lib/pyite/installed ]; then
  rpm -Uvh --quiet --oldpackage /opt/pyite/pkg/37/old/*.rpm >/dev/null 2>&1
  # what is installed at the start, so a change before Friday shows
  rpm -qa --qf '%{NAME} %{EPOCHNUM}:%{VERSION}-%{RELEASE}.%{ARCH}\n' | sort > /var/lib/pyite/rpm-start.txt
  touch /var/lib/pyite/installed
fi

ssh-keygen -A >/dev/null 2>&1
mkdir -p /root/.ssh && chmod 700 /root/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFSEkcOOjkoWRlCsgIAUP5/p629K3OETjZ6YyB2yo0ik root@scan1 (lab test key)' > /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
systemctl start sshd.service
touch /var/lib/pyite/ready
true
