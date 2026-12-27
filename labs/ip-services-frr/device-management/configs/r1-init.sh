# r1's management plane, as a Linux router has it: OpenSSH (with PAM), local accounts whose login
# shell is FRR's vtysh, and nothing listening yet except on the management port eth0.
ip route del default dev eth0 2>/dev/null
mgmt=$(ip -4 -o addr show dev eth0 | awk '{split($4, a, "/"); print a[1]; exit}')

# Local accounts. emergency: the break-glass account, a local password, full vtysh.
adduser -D -s /usr/bin/vtysh emergency
echo 'emergency:emergency-lab-pass' | chpasswd >/dev/null
addgroup emergency frrvty; addgroup emergency frr

# A viewer's shell: vtysh, but only commands that start with "show".
cat > /usr/local/bin/vtysh-viewer <<'SH'
#!/bin/sh
# Login shell for the viewer role: FRR's vtysh, show commands only.
run() {
  case "$1" in
    show|show\ *) vtysh -c "$1" ;;
    "") ;;
    *) echo "% viewer role: only show commands are allowed" ;;
  esac
}
if [ "$1" = "-c" ]; then run "$2"; exit 0; fi
echo "r1: viewer role, show commands only (exit to leave)"
while printf 'r1(viewer)# ' && read -r line; do
  [ "$line" = exit ] && break
  run "$line"
done
SH
chmod 755 /usr/local/bin/vtysh-viewer
echo /usr/bin/vtysh >> /etc/shells; echo /usr/local/bin/vtysh-viewer >> /etc/shells

# PAM for sshd: local accounts only, for now.
cat > /etc/pam.d/sshd <<'PAM'
# sshd's login checks, read top to bottom per phase (auth, account, session)
auth     required  pam_unix.so
account  required  pam_unix.so
session  required  pam_unix.so
PAM

# sshd: PAM for passwords, keys allowed, SFTP built in (so scp works whatever the login shell).
ssh-keygen -A >/dev/null
cat > /etc/ssh/sshd_config <<CONF
# r1's SSH server. It listens only where a ListenAddress line says.
ListenAddress $mgmt
UsePAM yes
PasswordAuthentication yes
KbdInteractiveAuthentication yes
PubkeyAuthentication yes
PermitRootLogin no
Subsystem sftp internal-sftp
CONF
/usr/sbin/sshd.pam
