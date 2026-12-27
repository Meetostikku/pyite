curl -s -o /usr/local/share/ca-certificates/harbor-lab-ca.crt http://ldap1.harbor.test/ca.crt
update-ca-certificates >/dev/null 2>&1
cat > /etc/sssd/sssd.conf <<'CONF'
[sssd]
services = nss, pam
domains = harbor

[domain/harbor]
id_provider = ldap
auth_provider = ldap
ldap_uri = ldap://ldap1.harbor.test
ldap_search_base = dc=harbor,dc=test
ldap_id_use_start_tls = true
ldap_tls_reqcert = demand
ldap_default_bind_dn = cn=sssd,ou=services,dc=harbor,dc=test
ldap_default_authtok = Sssd-2026
cache_credentials = true
access_provider = simple
simple_allow_groups = ops
CONF
chmod 600 /etc/sssd/sssd.conf
systemctl enable sssd >/dev/null 2>&1
systemctl restart sssd
