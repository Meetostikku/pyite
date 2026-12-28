# web1: the office's intranet on Apache, with Kerberos sign-in (mod_auth_gssapi).
# lab plumbing: this node's own name files. Names come from ns1's DNS (zone harbor.test): Kerberos builds a
# service's principal from its DNS name, so the realm needs real forward and reverse records (series names: off).
umount /etc/resolv.conf /etc/hosts /etc/hostname 2>/dev/null
printf 'web1\n' > /etc/hostname; hostname web1
printf '127.0.0.1\tlocalhost\n::1\tlocalhost ip6-localhost ip6-loopback\n' > /etc/hosts
printf 'nameserver 10.30.0.2\nsearch harbor.test\n' > /etc/resolv.conf
ip link set eth1 mtu 1500
ip addr add 10.30.0.22/24 dev eth1
# the office's Kerberos client settings, as every Harbor machine gets them (krb5.conf(5))
cat > /etc/krb5.conf <<'CONF'
[libdefaults]
    default_realm = HARBOR.TEST
    dns_lookup_kdc = false
    dns_lookup_realm = false

[realms]
    HARBOR.TEST = {
        kdc = kdc1.harbor.test
        admin_server = kdc1.harbor.test
    }

[domain_realm]
    .harbor.test = HARBOR.TEST
    harbor.test = HARBOR.TEST
CONF
# time: chrony asks ns1. chronyd runs with -x (/etc/default/chrony): it measures and reports the offset but never
# steers the clock, which every container shares with the VM (chronyd(8)). On a real server, drop the -x.
printf 'server ns1.harbor.test iburst\ndriftfile /var/lib/chrony/chrony.drift\n' > /etc/chrony/chrony.conf
systemctl enable --now chrony.service >/dev/null 2>&1
mkdir -p /var/www/intranet
printf '<h1>Harbor intranet</h1>\n<p>Signed in as %s.</p>\n' '<!--#echo var="REMOTE_USER" -->' > /var/www/intranet/index.shtml
# wait for kdc1's kadmind (the nodes start together)
for i in $(seq 90); do kadmin -p alice/admin -w Admin-2026 -q "getprinc alice" >/dev/null 2>&1 && break; sleep 2; done
kadmin -p alice/admin -w Admin-2026 -q "ktadd -k /etc/apache2/http.keytab HTTP/web1.harbor.test" >/dev/null 2>&1
chgrp www-data /etc/apache2/http.keytab; chmod 640 /etc/apache2/http.keytab
cat > /etc/apache2/conf-available/intranet.conf <<'CONF'
Alias /intranet /var/www/intranet
<Directory /var/www/intranet>
    Options +Includes
    AddOutputFilter INCLUDES .shtml
    DirectoryIndex index.shtml
    AuthType GSSAPI
    AuthName "Harbor intranet"
    GssapiCredStore keytab:/etc/apache2/http.keytab
    GssapiAllowedMech krb5
    Require valid-user
</Directory>
CONF
a2enmod -q include auth_gssapi >/dev/null; a2enconf -q intranet >/dev/null
systemctl enable --now apache2 >/dev/null 2>&1; systemctl reload apache2
true
