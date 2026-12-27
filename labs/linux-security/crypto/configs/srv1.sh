# srv1: the office server. Lab 1 gives it a certificate from the office's own CA; lab 2 is bob's machine.
ip link set eth1 mtu 1500
ip addr add 192.168.1.10/24 dev eth1
grep -q 'srv1.office.test' /etc/hosts || echo '192.168.1.10 srv1.office.test srv1' >> /etc/hosts
mkdir -p /root/answers
id alice >/dev/null 2>&1 || useradd -m -s /bin/bash alice
id bob >/dev/null 2>&1 || useradd -m -s /bin/bash bob

install -d -m 700 -o alice -g alice /home/alice/.ssh

# /srv/drop: a shared drop folder, sticky like /tmp, for files that are safe to share
install -d -m 1777 /srv/drop

# --- lab 1 (tls-certificates): the page the TLS service will serve, and the folder for its certificate
mkdir -p /srv/www /etc/ssl/office
printf 'Office intranet: served over TLS by srv1\n' > /srv/www/index.html

# --- lab 2 (gpg): the payroll file bob (payroll) will send alice encrypted
printf 'name,salary\nalice,4100\nbob,3900\n' > /home/bob/payroll.csv
chown bob:bob /home/bob/payroll.csv; chmod 600 /home/bob/payroll.csv

# the image ships no SSH host keys: make them, then start sshd
ssh-keygen -A >/dev/null
systemctl enable --now ssh >/dev/null 2>&1

# lab plumbing, at start-up only: ws1 sends root's and alice's public keys here once, and alice's login here
# trusts both; srv1 sends its host key back so ws1 can check it
setsid sh -c 'for i in $(seq 90); do
  if timeout 5 nc -l 7999 > /run/ws1.keys 2>/dev/null && grep -q "^ssh-ed25519 " /run/ws1.keys; then
    install -o alice -g alice -m 600 /run/ws1.keys /home/alice/.ssh/authorized_keys; break
  fi
done
for i in $(seq 90); do nc -N -w 3 192.168.1.20 7998 < /etc/ssh/ssh_host_ed25519_key.pub 2>/dev/null && exit 0; sleep 1; done' >/dev/null 2>&1 < /dev/null &
true
