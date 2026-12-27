sed -i 's|^ldap_search_base = .*|ldap_search_base = dc=harbor,dc=test|' /etc/sssd/sssd.conf
systemctl stop sssd
sss_cache -E 2>/dev/null || true
systemctl start sssd
for i in $(seq 30); do id -nG bob 2>/dev/null | grep -qw ops && break; sleep 1; done
