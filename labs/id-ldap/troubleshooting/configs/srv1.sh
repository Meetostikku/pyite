# srv1: an application server that reads the directory through SSSD over StartTLS.
# Every office account may log in; the helpdesk may restart its web server (nginx) through sudo.
ip link set eth1 mtu 1500
ip addr add 10.20.0.21/24 dev eth1
# lab plumbing: the office's full names
grep -q 'harbor.test' /etc/hosts || printf '%s\n' \
  '10.20.0.11 ldap1.harbor.test' '10.20.0.12 ldap2.harbor.test' '10.20.0.21 srv1.harbor.test' '10.20.0.22 srv2.harbor.test' '10.20.0.31 ws1.harbor.test' >> /etc/hosts
systemctl enable --now ssh >/dev/null 2>&1
# lab plumbing: Debian also ships sssd-sudo.socket, which starts a sudo responder on first use (sssd-sudo(5)).
# These servers list sudo in sssd.conf's services line instead, so the socket is masked: one way, not two.
systemctl mask --now sssd-sudo.socket >/dev/null 2>&1
systemctl enable --now nginx >/dev/null 2>&1
cat > /etc/sssd/sssd.conf <<'CONF'
[sssd]
services = nss, pam, sudo
domains = harbor

[domain/harbor]
id_provider = ldap
auth_provider = ldap
ldap_uri = ldap://ldap1.harbor.test, ldap://ldap2.harbor.test
ldap_search_base = dc=harbor,dc=test
ldap_sudo_search_base = ou=sudoers,dc=harbor,dc=test
ldap_sudo_smart_refresh_interval = 60
ldap_id_use_start_tls = true
ldap_tls_reqcert = demand
ldap_default_bind_dn = cn=sssd,ou=services,dc=harbor,dc=test
ldap_default_authtok = Sssd-2026
cache_credentials = true

CONF
chmod 600 /etc/sssd/sssd.conf
# lab plumbing: wait for ldap1's CA certificate, trust it, then start SSSD
setsid sh -c 'for i in $(seq 120); do  # leak-ok: 120
  curl -sf -o /usr/local/share/ca-certificates/harbor-lab-ca.crt http://ldap1.harbor.test/ca.crt && break; sleep 1
done; update-ca-certificates >/dev/null 2>&1; systemctl enable --now sssd' >/dev/null 2>&1 < /dev/null &
true
