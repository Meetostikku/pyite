# r1: the office router, FRR on Linux. Its management plane: OpenSSH with PAM, and pam_radius (built into
# pyite/frr) ready to ask RADIUS. Logins are local only until the lab's Task sends them to radius1.
ip route del default dev eth0 2>/dev/null
# the desk VLANs arrive tagged on eth1 from sw1 (802.1Q subinterfaces); answer ARP only for the address of the
# interface asked on, so a desk sees the gateway of its own VLAN only
for v in 10 30; do ip link show eth1.$v >/dev/null 2>&1 || ip link add link eth1 name eth1.$v type vlan id $v; ip link set eth1.$v up; done
sysctl -qw net.ipv4.conf.all.arp_ignore=1 net.ipv4.conf.all.rp_filter=0

# The login shell of every network account: FRR's vtysh for an administrator, show commands only for a viewer.
# The level comes from RADIUS (Management-Privilege-Level, RFC 5607): pam_radius puts it in the session's
# environment as Privilege=N (its privilege_level option). No level, or a local login: viewer.
cat > /usr/local/bin/vtysh-role <<'SH'
#!/bin/sh
# r1's login shell: privilege 15 gets FRR's full vtysh; anything else gets show commands only.
lvl=${Privilege:-0}
if [ "$lvl" -ge 15 ] 2>/dev/null; then
  [ "$1" = "-c" ] && exec vtysh -c "$2"
  exec vtysh
fi
run() {
  case "$1" in
    show|show\ *) vtysh -c "$1" ;;
    "") ;;
    *) echo "% privilege $lvl (viewer): only show commands are allowed" ;;
  esac
}
if [ "$1" = "-c" ]; then run "$2"; exit 0; fi
echo "r1: privilege $lvl, show commands only (exit to leave)"
while printf 'r1(viewer)# ' && read -r line; do
  [ "$line" = exit ] && break
  run "$line"
done
SH
chmod 755 /usr/local/bin/vtysh-role
grep -q vtysh-role /etc/shells || echo /usr/local/bin/vtysh-role >> /etc/shells
# Accounts. Linux must know a user's name (NSS) before sshd lets them in, so the network team has an account here
# with no password of its own (locked) and the role shell: RADIUS checks the password and gives the level.
# emergency: the break-glass account, the only local password (lab-only test value).
for u in alice bob carol dave erin; do
  id $u >/dev/null 2>&1 || { adduser -D -s /usr/local/bin/vtysh-role $u; addgroup $u frrvty; addgroup $u frr; }
done
id emergency >/dev/null 2>&1 || { adduser -D -s /usr/bin/vtysh emergency; addgroup emergency frrvty; addgroup emergency frr; }
echo 'emergency:Emergency-Glass-2026' | chpasswd >/dev/null 2>&1
grep -q '^/usr/bin/vtysh$' /etc/shells || echo /usr/bin/vtysh >> /etc/shells

# PAM for sshd: local passwords only, for now (the lab's Task 3 adds RADIUS)
cat > /etc/pam.d/sshd <<'PAM'
# sshd's login checks, read top to bottom per phase (auth, account, session)
auth     required  pam_unix.so
account  required  pam_unix.so
session  required  pam_unix.so
PAM
ssh-keygen -A >/dev/null
cat > /etc/ssh/sshd_config <<CONF
# r1's SSH server, on its server-room address
ListenAddress 10.60.0.1
UsePAM yes
PasswordAuthentication yes
KbdInteractiveAuthentication yes
PubkeyAuthentication no
PermitRootLogin no
PermitUserEnvironment no
Subsystem sftp internal-sftp
CONF
# sshd listens on 10.60.0.1 only: wait until FRR has put it on eth2
for i in $(seq 120); do ip -4 addr show dev eth2 | grep -q 10.60.0.1/ && break; sleep 1; done
/usr/sbin/sshd.pam
true
