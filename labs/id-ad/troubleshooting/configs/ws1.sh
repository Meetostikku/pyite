# ws1: the admin workstation: dig, kinit, samba-tool and ldapsearch against the DCs, smbclient to fs1.
# lab plumbing: this node's own name files. Active Directory finds its domain controllers through DNS, so names
# come from the DCs' zone ad.harbor.test, not from PYITE's name list (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'ws1\n' > /etc/hostname; hostname ws1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.40.0.31\tws1.ad.harbor.test ws1\n' > /etc/hosts
printf 'nameserver 10.40.0.11\nnameserver 10.40.0.12\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.40.0.31/24 dev eth1
# the office's Kerberos client settings: the realm is the domain's, and the KDCs are found in DNS (SRV records
# _kerberos._udp.ad.harbor.test), as every member of an AD domain finds them (krb5.conf(5), dns_lookup_kdc)
cat > /etc/krb5.conf <<'CONF'
[libdefaults]
    default_realm = AD.HARBOR.TEST
    dns_lookup_kdc = true
    dns_lookup_realm = false
CONF
# alice's ssh settings: GSSAPI on, so a ticket signs her in
mkdir -p /root/.ssh; printf 'Host *.ad.harbor.test\n    GSSAPIAuthentication yes\n' > /root/.ssh/config
# the office at lab start
for i in $(seq 200); do samba-tool user show bob -H ldap://10.40.0.12 -U administrator%Harbor-Admin-2026 >/dev/null 2>&1 && break; sleep 3; done
for ip in 10.40.0.11 10.40.0.12; do
  printf '[libdefaults]\n default_realm = AD.HARBOR.TEST\n[realms]\n AD.HARBOR.TEST = {\n  kdc = %s\n }\n' $ip > /run/.k.conf
  for i in 1 2 3 4 5 6; do echo Bob-2025 | KRB5_CONFIG=/run/.k.conf kinit -c FILE:/run/.k.cc bob >/dev/null 2>&1; done
done
rm -f /run/.k.conf /run/.k.cc
