# fs1: the office file server, set up as a domain member but not yet joined.
# lab plumbing: this node's own name files. Active Directory finds its domain controllers through DNS, so names
# come from the DCs' zone ad.harbor.test, not from PYITE's name list (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'fs1\n' > /etc/hostname; hostname fs1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n10.40.0.22\tfs1.ad.harbor.test fs1\n' > /etc/hosts
printf 'nameserver 10.40.0.11\nnameserver 10.40.0.12\nsearch ad.harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.40.0.22/24 dev eth1
# the office's Kerberos client settings: the realm is the domain's, and the KDCs are found in DNS (SRV records
# _kerberos._udp.ad.harbor.test), as every member of an AD domain finds them (krb5.conf(5), dns_lookup_kdc)
cat > /etc/krb5.conf <<'CONF'
[libdefaults]
    default_realm = AD.HARBOR.TEST
    dns_lookup_kdc = true
    dns_lookup_realm = false
CONF
# the member server settings of lab ad-domain-file-share; joining is the admin's job (net ads join)
cat > /etc/samba/smb.conf <<'CONF'
[global]
    workgroup = HARBOR
    realm = AD.HARBOR.TEST
    security = ads
    interfaces = lo eth1
    bind interfaces only = yes
    kerberos method = secrets and keytab
    idmap config * : backend = tdb
    idmap config * : range = 3000-7999
    idmap config HARBOR : backend = rid
    idmap config HARBOR : range = 10000-999999
    template shell = /bin/bash
    template homedir = /home/%U
CONF
grep -q '^passwd:.*winbind' /etc/nsswitch.conf || sed -i -E '/^(passwd|group):/ s/$/ winbind/' /etc/nsswitch.conf
# the office's host names
printf '10.40.0.111\tdc1.ad.harbor.test dc1\n10.40.0.112\tdc2.ad.harbor.test dc2\n' >> /etc/hosts
