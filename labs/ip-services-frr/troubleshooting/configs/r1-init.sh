# r1's services on Linux: the system logger, the guest filter (nftables), and logins (OpenSSH with
# PAM: RADIUS on noc for central accounts, local accounts for when noc is unreachable).
ip route del default dev eth0 2>/dev/null
syslogd -O /var/log/messages

# --- The guest filter: traffic arriving from the guest Wi-Fi (eth3), read top to bottom.
nft add table inet acl
nft add chain inet acl forward '{ type filter hook forward priority 0; policy accept; }'
nft add chain inet acl guest-in
nft add rule inet acl forward iifname eth3 jump guest-in comment '"guest Wi-Fi: the Internet only"'
nft add rule inet acl guest-in meta l4proto tcp accept comment '"entry 10: guests may browse"'
nft add rule inet acl guest-in ip daddr 192.168.0.0/16 drop comment '"entry 20: guests never reach the internal networks"'
nft add rule inet acl guest-in accept comment '"entry 1000: everything else: ping, DNS"'

# --- Accounts. emergency: the break-glass account, a local password, full vtysh.
adduser -D -s /usr/bin/vtysh emergency
echo 'emergency:emergency-lab-pass' | chpasswd >/dev/null
addgroup emergency frrvty; addgroup emergency frr
# bob: a central account (his password is on noc), with the viewer role: show commands only.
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
adduser -D -s /usr/local/bin/vtysh-viewer bob; addgroup bob frrvty

# --- Logins: RADIUS on noc, then the local accounts; accounting to noc.
echo '192.168.2.10 lab-radius-secret 3' > /etc/pam_radius_auth.conf; chmod 600 /etc/pam_radius_auth.conf
cat > /etc/pam.d/sshd <<'PAM'
# sshd's login checks, read top to bottom per phase (auth, account, session)
auth     sufficient  pam_radius_auth.so
auth     required    pam_unix.so
account  required    pam_unix.so
session  required    pam_unix.so
session  optional    pam_radius_auth.so
PAM
ssh-keygen -A >/dev/null
cat > /etc/ssh/sshd_config <<'CONF'
UsePAM yes
PasswordAuthentication yes
KbdInteractiveAuthentication yes
PermitRootLogin no
Subsystem sftp internal-sftp
CONF
/usr/sbin/sshd.pam
