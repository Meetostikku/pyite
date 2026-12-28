sed -i 's/^services = nss, pam$/services = nss, pam, sudo/' /etc/sssd/sssd.conf
grep -q '^ldap_sudo_search_base' /etc/sssd/sssd.conf || echo 'ldap_sudo_search_base = ou=sudoers,dc=harbor,dc=test' >> /etc/sssd/sssd.conf
systemctl restart sssd
# SSSD fetches every rule about 10 seconds after it starts (its first full refresh)
for i in $(seq 30); do sudo -l -U bob 2>/dev/null | grep -q '(ALL) ALL' && break; sleep 1; done
sudo -l -U dave >/dev/null 2>&1
