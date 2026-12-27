# srv2: the office build server, a Linux member joined at lab start (adcli, SSSD).
# lab plumbing: this node's own name files. Active Directory finds its domain controllers through DNS, so names
# come from the DCs' zone ad.harbor.test, not from PYITE's name list (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'srv2\n' > /etc/hostname; hostname srv2
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.40.0.23\tsrv2.ad.harbor.test srv2\n' > /etc/hosts
printf 'nameserver 10.40.0.11\nnameserver 10.40.0.12\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.40.0.23/24 dev eth1
# the office's Kerberos client settings: the realm is the domain's, and the KDCs are found in DNS (SRV records
# _kerberos._udp.ad.harbor.test), as every member of an AD domain finds them (krb5.conf(5), dns_lookup_kdc)
cat > /etc/krb5.conf <<'CONF'
[libdefaults]
    default_realm = AD.HARBOR.TEST
    dns_lookup_kdc = true
    dns_lookup_realm = false
CONF
for i in $(seq 150); do samba-tool domain info 10.40.0.11 >/dev/null 2>&1 && host -t SRV _ldap._tcp.ad.harbor.test 10.40.0.11 >/dev/null 2>&1 && break; sleep 2; done
for i in $(seq 60); do samba-tool user show alice -H ldap://10.40.0.11 -U administrator%Harbor-Admin-2026 >/dev/null 2>&1 && break; sleep 2; done
adcli testjoin --domain=ad.harbor.test >/dev/null 2>&1 ||
  echo 'Harbor-Admin-2026' | adcli join --stdin-password --domain=ad.harbor.test -U administrator >/dev/null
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
printf 'GSSAPIAuthentication yes\n' > /etc/ssh/sshd_config.d/gssapi.conf
systemctl restart ssh
# the server as it came back from maintenance
cp -p /etc/krb5.keytab /run/.k
adcli update --domain=ad.harbor.test --computer-password-lifetime=0 >/dev/null 2>&1
cp -p /run/.k /etc/krb5.keytab; rm -f /run/.k
systemctl stop sssd; rm -f /var/lib/sss/db/* /var/lib/sss/mc/*; systemctl start sssd
