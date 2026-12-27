# srv1: a Linux server, joined to the domain in lab ad-domain-join-linux (adcli, SSSD).
# lab plumbing: this node's own name files. Active Directory finds its domain controllers through DNS, so names
# come from the DCs' zone ad.harbor.test, not from PYITE's name list (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'srv1\n' > /etc/hostname; hostname srv1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.40.0.21\tsrv1.ad.harbor.test srv1\n' > /etc/hosts
printf 'nameserver 10.40.0.11\nnameserver 10.40.0.12\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.40.0.21/24 dev eth1
# the office's Kerberos client settings: the realm is the domain's, and the KDCs are found in DNS (SRV records
# _kerberos._udp.ad.harbor.test), as every member of an AD domain finds them (krb5.conf(5), dns_lookup_kdc)
cat > /etc/krb5.conf <<'CONF'
[libdefaults]
    default_realm = AD.HARBOR.TEST
    dns_lookup_kdc = true
    dns_lookup_realm = false
CONF
