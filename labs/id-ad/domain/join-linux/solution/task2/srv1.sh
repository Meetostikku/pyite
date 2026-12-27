cat > /etc/sssd/sssd.conf <<'CONF'
[sssd]
domains = ad.harbor.test
services = nss, pam

[domain/ad.harbor.test]
id_provider = ad
access_provider = ad
ad_domain = ad.harbor.test
krb5_realm = AD.HARBOR.TEST
ldap_id_mapping = true
use_fully_qualified_names = true
fallback_homedir = /home/%u@%d
default_shell = /bin/bash
ad_gpo_access_control = permissive
dyndns_update = true
dyndns_iface = eth1
dyndns_refresh_interval = 60
CONF
chmod 600 /etc/sssd/sssd.conf
grep -q '^includedir /var/lib/sss/pubconf/krb5.include.d/' /etc/krb5.conf || sed -i '1i includedir /var/lib/sss/pubconf/krb5.include.d/' /etc/krb5.conf
systemctl enable --now sssd >/dev/null 2>&1; systemctl restart sssd
for i in $(seq 40); do id alice@ad.harbor.test >/dev/null 2>&1 && break; sleep 3; done
for i in $(seq 100); do host srv1.ad.harbor.test 10.40.0.11 >/dev/null 2>&1 && break; sleep 3; done
