sed -i 's|^ldap_uri = .*|ldap_uri = ldap://ldap1.harbor.test, ldap://ldap2.harbor.test|' /etc/sssd/sssd.conf
systemctl reset-failed sssd 2>/dev/null
systemctl restart sssd
