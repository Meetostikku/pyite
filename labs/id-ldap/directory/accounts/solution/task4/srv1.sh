grep -q '^ldap_access_order' /etc/sssd/sssd.conf || printf '%s\n' 'access_provider = ldap' 'ldap_access_order = ppolicy' \
  'ldap_pwdlockout_dn = cn=default,ou=policies,dc=harbor,dc=test' >> /etc/sssd/sssd.conf
systemctl restart sssd
for i in $(seq 30); do id alice >/dev/null 2>&1 && break; sleep 1; done
