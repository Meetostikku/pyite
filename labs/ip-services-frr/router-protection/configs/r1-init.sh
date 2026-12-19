# r1's management plane: OpenSSH listening on every address (as many routers do out of the box), and
# one local account, ops, whose login shell is FRR's vtysh. No filter in front of anything yet.
adduser -D -s /usr/bin/vtysh ops
echo 'ops:ops-lab-pass' | chpasswd >/dev/null
addgroup ops frrvty; addgroup ops frr
echo /usr/bin/vtysh >> /etc/shells
cat > /etc/ssh/sshd_config <<'CONF'
# r1's SSH server, on every address. MaxStartups is set to 20, as SR Linux sets it; LoginGraceTime stays at its default.
MaxStartups 20
PasswordAuthentication yes
PermitRootLogin no
CONF
ssh-keygen -A >/dev/null 2>&1
/usr/sbin/sshd
