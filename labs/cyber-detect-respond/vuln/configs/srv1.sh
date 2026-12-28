# srv1: the shop's web server, published to the internet through the site's firewall.
# It runs AlmaLinux 10 with two packages left at their AlmaLinux 10.0 versions, as a server is when nobody has
# patched it for a year and a half: sudo 1.9.15-8.p5.el10 and git-core 2.47.1-2.el10_0. The labs of soc-vuln
# scan it, rank what they find, patch it from the site's own package mirror (repo1) and scan it again.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1 2>/dev/null

# The old packages, installed once from the image's copy of AlmaLinux 10.0's vault (offline: the files are in
# the image). The marker keeps a restarted node from undoing a patch.
mkdir -p /var/lib/pyite
if [ ! -e /var/lib/pyite/soc-vuln-old ]; then
  rpm -Uvh --quiet --oldpackage /opt/pyite/pkg/37/old/*.rpm >/dev/null 2>&1
  # what is installed at the start: the patch lab compares against it, so only the planned packages change
  rpm -qa --qf '%{NAME} %{EPOCHNUM}:%{VERSION}-%{RELEASE}.%{ARCH}\n' | sort > /var/lib/pyite/rpm-start.txt
  touch /var/lib/pyite/soc-vuln-old
fi

# This site has no internet: its servers take packages only from the site's mirror. AlmaLinux's public
# repositories are turned off (dnf would otherwise stop at the first one it can't reach).
for f in /etc/yum.repos.d/almalinux-*.repo; do sed -i 's/^enabled=1/enabled=0/' "$f"; done

# SSH: the scanner's key (a lab test key, made for this lab only) may log in as root, the way an
# authenticated scan logs in.
ssh-keygen -A >/dev/null 2>&1
mkdir -p /root/.ssh && chmod 700 /root/.ssh
echo 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFSEkcOOjkoWRlCsgIAUP5/p629K3OETjZ6YyB2yo0ik root@scan1 (lab test key)' > /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
systemctl start sshd.service

# The shop's public web page (nginx on port 80).
cat > /usr/share/nginx/html/index.html <<'HTML'
<!doctype html><title>Harbour Books</title><h1>Harbour Books</h1><p>Open Monday to Saturday.</p>
HTML
systemctl start nginx.service
firewall-cmd -q --add-service=http && firewall-cmd -q --permanent --add-service=http
true
