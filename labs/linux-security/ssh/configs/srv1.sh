# srv1: the office server. alice has an account with a password; an installer left a drop-in that allows root.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
mkdir -p /root/answers
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash alice
id bob >/dev/null 2>&1 || useradd -m -s /bin/bash bob
echo 'alice:tulip-meadow-42' | chpasswd
echo 'bob:tulip-meadow-42' | chpasswd
echo 'root:vendor-setup-1' | chpasswd
# --- lab 2 (server): a backup vendor's installer dropped this in, years ago
cat > /etc/ssh/sshd_config.d/10-vendor.conf <<'X'
# Added by the BackupPro installer so its support team can log in.
PermitRootLogin yes
PasswordAuthentication yes
X
ssh-keygen -A >/dev/null
systemctl enable --now ssh >/dev/null 2>&1
true
