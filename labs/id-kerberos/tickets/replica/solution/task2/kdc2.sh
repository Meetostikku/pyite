# the same realm settings as kdc1, and the principals that may send kdc2 a database
cat > /etc/krb5kdc/kdc.conf <<'CONF'
[kdcdefaults]
    kdc_listen = 88
    kdc_tcp_listen = 88

[realms]
    HARBOR.TEST = {
        database_name = /var/lib/krb5kdc/principal
        key_stash_file = /etc/krb5kdc/stash
        acl_file = /etc/krb5kdc/kadm5.acl
        max_life = 10h 0m 0s
        max_renewable_life = 7d 0h 0m 0s
        supported_enctypes = aes256-cts-hmac-sha1-96:normal aes128-cts-hmac-sha1-96:normal
        default_principal_flags = +preauth
    }
CONF
printf 'host/kdc1.harbor.test@HARBOR.TEST\nhost/kdc2.harbor.test@HARBOR.TEST\n' > /etc/krb5kdc/kpropd.acl
systemctl enable --now krb5-kpropd >/dev/null 2>&1
for i in $(seq 20); do ss -lnt | grep -q ':754 ' && break; sleep 1; done
true
