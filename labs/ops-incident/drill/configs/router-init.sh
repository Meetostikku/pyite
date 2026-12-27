#!/bin/sh
# edge1, edge2, core1, core2: the management plane. An address on the ops LAN (192.168.0.0/24), OpenSSH on that
# address only, and the account netops, whose login shell is vtysh: `ssh edge2 'show bgp summary'` runs the command
# in FRR and prints its output. The address is set in the Linux kernel, not in FRR, like a management port the routing
# configuration never touches, so no change made through it can cut it off.
h=$(hostname)
case $h in edge1) n=1 ;; edge2) n=2 ;; core1) n=3 ;; core2) n=4 ;; *) exit 0 ;; esac
ip addr add 192.168.0.$n/24 dev eth1 2>/dev/null
ip link set eth1 mtu 1500 up
ip route del default dev eth0 2>/dev/null
# netops: key logins only (no password at all); group frrvty may run vtysh
grep -q '^/usr/bin/vtysh$' /etc/shells || echo /usr/bin/vtysh >> /etc/shells
id netops >/dev/null 2>&1 || adduser -D -s /usr/bin/vtysh netops
sed -i 's/^netops:!/netops:*/' /etc/shadow
addgroup netops frrvty 2>/dev/null
mkdir -p /home/netops/.ssh
# who may log in: you on ctl (root's key there), sam on ctl (the incident bots act as him) and the pipeline on
# git (the runner's account ci). Test key pairs for
# this lab series only: ctl and git hold the private halves.
cat > /home/netops/.ssh/authorized_keys <<'KEYS'
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOG883+Z43261+t1tCxrIS9hrYDivyekJUsbb5O/n2cC you@ctl (lab test key)
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJFYUXj1dYGMKlloz4XvdvvDWnZSu4wHgHzrrC1obgOb ci@git (lab test key)
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM4LiOpCzmTvwTr6/dD5mhe2TOciyKCdirHln+Y6Y07T sam@ctl (lab test key)
KEYS
chown -R netops:netops /home/netops/.ssh; chmod 700 /home/netops/.ssh; chmod 600 /home/netops/.ssh/authorized_keys
ssh-keygen -A >/dev/null
# The pipeline's deploy: the runner (account ci on git) may log in as root with its key, but only to run frr-apply
# (a forced command, below): it sends a whole FRR configuration on standard input and frr-apply applies only the
# difference with FRR's own frr-reload.py. Nothing else can be run that way.
sed -i 's/^root:!/root:*/' /etc/shadow
mkdir -p /root/.ssh && chmod 700 /root/.ssh
echo 'command="/usr/local/bin/frr-apply",no-port-forwarding,no-pty ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJFYUXj1dYGMKlloz4XvdvvDWnZSu4wHgHzrrC1obgOb ci@git (lab test key)' > /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
mkdir -p /run/frr-apply
cat > /usr/local/bin/frr-apply <<'SH'
#!/bin/sh
# frr-apply [COMMIT]: apply the FRR configuration on standard input to this router (the pipeline's deploy step).
# A dry run first (vtysh --dryrun); then frr-reload.py applies only the lines that differ. Every run is logged in
# /var/log/frr-apply.log with its time in UTC, the commit and the lines added or removed.
set -u
set -- ${SSH_ORIGINAL_COMMAND:-} ${1:-}
c=/run/frr-apply/candidate.conf; log=/var/log/frr-apply.log; commit=${2:-${1:-unknown}}
cat > $c
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
# the running configuration before anything else touches it (the dry run included)
vtysh -c 'show running-config' | grep -v '^frr version' > /run/frr-apply/before
if ! out=$(vtysh --dryrun -f $c 2>&1); then
  echo "$(now) $(hostname) commit=$commit rejected: $out" >> $log; echo "rejected by FRR:"; echo "$out"; exit 1
fi
python3 /usr/lib/frr/frr-reload.py --reload $c >/run/frr-apply/reload.out 2>&1 ||
  { echo "$(now) $(hostname) commit=$commit reload FAILED" >> $log; echo "$(hostname): reload failed"; cat /run/frr-apply/reload.out; exit 1; }
# a daemon can show a change in its running configuration a moment after the reload returns: look again for up to 5 s
for i in 1 2 3 4 5 6 7 8 9 10; do
  vtysh -c 'show running-config' | grep -v '^frr version' > /run/frr-apply/after
  d=$(diff -U0 /run/frr-apply/before /run/frr-apply/after | grep -E '^[-+][^-+]' | sed 's/^-/- /; s/^+/+ /')   # BusyBox diff: unified format only
  [ -n "$d" ] && break; sleep 0.5
done
if [ -z "$d" ]; then echo "$(now) $(hostname) commit=$commit no change" >> $log; echo "$(hostname): no change"; exit 0; fi
printf '%s\n' "$d" | while IFS= read -r l; do echo "$(now) $(hostname) commit=$commit applied: $l" >> $log; done
echo "$(hostname): applied"; printf '%s\n' "$d"
SH
chmod 755 /usr/local/bin/frr-apply
cat > /etc/ssh/sshd_config <<CONF
ListenAddress 192.168.0.$n
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitRootLogin forced-commands-only
Subsystem sftp internal-sftp
CONF
/usr/sbin/sshd
