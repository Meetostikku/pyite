# srv1: an application server, where every office account may log in. It has no directory accounts until lab ldap-directory-sssd
# points SSSD at the directory; its OpenSSH server is on, for those logins.
ip link set eth1 mtu 1500
ip addr add 10.20.0.21/24 dev eth1
# lab plumbing: the office's full names (DNS for harbor.test comes in the Kerberos module)
grep -q 'harbor.test' /etc/hosts || printf '%s\n' \
  '10.20.0.11 ldap1.harbor.test' '10.20.0.12 ldap2.harbor.test' '10.20.0.21 srv1.harbor.test' \
  '10.20.0.22 srv2.harbor.test' '10.20.0.31 ws1.harbor.test' >> /etc/hosts
mkdir -p /root/answers
systemctl enable --now ssh >/dev/null 2>&1
# lab plumbing: Debian also ships sssd-sudo.socket, which starts a sudo responder on first use (sssd-sudo(5)).
# These servers list sudo in sssd.conf's services line instead, so the socket is masked: one way, not two.
systemctl mask --now sssd-sudo.socket >/dev/null 2>&1
true
