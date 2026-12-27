# dc2: the second domain controller, joined at lab start.
# lab plumbing: this node's own name files. Active Directory finds its domain controllers through DNS, so names
# come from the DCs' zone ad.harbor.test, not from PYITE's name list (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'dc2\n' > /etc/hostname; hostname dc2
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.40.0.12\tdc2.ad.harbor.test dc2\n' > /etc/hosts
printf 'nameserver 10.40.0.11\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.40.0.12/24 dev eth1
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
if [ ! -e /var/lib/samba/private/sam.ldb ]; then
  rm -f /etc/samba/smb.conf
  samba-tool domain join ad.harbor.test DC -U administrator --password='Harbor-Admin-2026' --dns-backend=SAMBA_INTERNAL \
    --option='interfaces = lo eth1' --option='bind interfaces only = yes' --option='idmap_ldb:use rfc2307 = yes' >/dev/null 2>&1
fi
cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
systemctl unmask samba-ad-dc >/dev/null 2>&1
systemctl enable --now samba-ad-dc >/dev/null 2>&1
for i in $(seq 60); do samba-tool drs showrepl --summary 2>/dev/null | grep -q "ALL GOOD" && break; sleep 3; done
