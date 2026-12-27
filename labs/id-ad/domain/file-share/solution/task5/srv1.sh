sed -i 's/^ldap_id_mapping = true$/ldap_id_mapping = false/' /etc/sssd/sssd.conf
# the IDs change, and SSSD can't change an ID it has cached: remove the cache (sssd-ldap(5), ID MAPPING)
systemctl stop sssd; rm -f /var/lib/sss/db/* /var/lib/sss/mc/*; systemctl start sssd
for i in $(seq 40); do [ "$(id -u alice@ad.harbor.test 2>/dev/null)" = 10101 ] && break; sleep 3; done
# home folders made under the old numbers go to their owners' new ones
for h in /home/*@ad.harbor.test; do [ -d "$h" ] && chown -R "${h#/home/}:" "$h"; done; true
