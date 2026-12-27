# the partner's realm, with the same settings as Harbor's (kdc.conf(5)); a lab master password, passed with -P
cat > /etc/krb5kdc/kdc.conf <<'CONF'
[kdcdefaults]
    kdc_listen = 88
    kdc_tcp_listen = 88

[realms]
    PARTNER.TEST = {
        database_name = /var/lib/krb5kdc/principal
        key_stash_file = /etc/krb5kdc/stash
        acl_file = /etc/krb5kdc/kadm5.acl
        max_life = 10h 0m 0s
        max_renewable_life = 7d 0h 0m 0s
        supported_enctypes = aes256-cts-hmac-sha1-96:normal aes128-cts-hmac-sha1-96:normal
        default_principal_flags = +preauth
    }
CONF
[ -s /var/lib/krb5kdc/principal ] || kdb5_util create -s -r PARTNER.TEST -P Partner-Master-2026 >/dev/null 2>&1
systemctl enable --now krb5-kdc >/dev/null 2>&1
kadmin.local -q "addprinc -randkey host/kdc3.partner.test" >/dev/null 2>&1
kadmin.local -q "addprinc -pw Dave-Partner-2026 dave" >/dev/null 2>&1
klist -k /etc/krb5.keytab 2>/dev/null | grep -q ' host/kdc3.partner.test@' || kadmin.local -q "ktadd -k /etc/krb5.keytab host/kdc3.partner.test" >/dev/null 2>&1
chmod 600 /etc/krb5.keytab
true
