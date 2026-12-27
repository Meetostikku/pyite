# app1: the order system's application server on the server LAN (AlmaLinux 10). It was installed from the
# AlmaLinux 10.0 packages and patched yesterday from the site's tested updates, as the ticket says: dnf
# upgraded sudo and git-core from the repository site-mirror, with signature checking on.
ip link set eth1 mtu 1500
ip addr add 192.168.30.11/24 dev eth1 2>/dev/null
ip route del default dev eth0 2>/dev/null || true
ip route replace default via 192.168.30.1

# This site has no internet: its servers take packages only from the site's tested updates (a copy of
# them is on every server, in /opt/pyite/pkg/37/fixed). AlmaLinux's public repositories are turned off.
for f in /etc/yum.repos.d/almalinux-*.repo; do sed -i 's/^enabled=1/enabled=0/' "$f"; done
[ -f /etc/yum.repos.d/site-mirror.repo ] || cat > /etc/yum.repos.d/site-mirror.repo <<'REPO'
[site-mirror]
name=Site mirror (tested AlmaLinux 10 updates)
baseurl=file:///opt/pyite/pkg/37/fixed
enabled=1
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-AlmaLinux-10
REPO

# The server's history, once: installed with the AlmaLinux 10.0 versions, then patched from the mirror.
mkdir -p /var/lib/pyite
if [ ! -e /var/lib/pyite/installed ]; then
  rpm -Uvh --quiet --oldpackage /opt/pyite/pkg/37/old/*.rpm >/dev/null 2>&1
  dnf -y -q upgrade sudo git-core >/dev/null 2>&1
  touch /var/lib/pyite/installed
fi

# SSH: the scanner's key (a lab test key, made for this lab only) may log in as root, as an authenticated
# scan does.
ssh-keygen -A >/dev/null 2>&1
mkdir -p /root/.ssh && chmod 700 /root/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFSEkcOOjkoWRlCsgIAUP5/p629K3OETjZ6YyB2yo0ik root@scan1 (lab test key)' > /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
systemctl start sshd.service
touch /var/lib/pyite/ready
true
