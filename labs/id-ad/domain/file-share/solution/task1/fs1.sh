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
net ads testjoin >/dev/null 2>&1 || echo 'Harbor-Admin-2026' | net ads join -U administrator >/dev/null 2>&1
grep -q '^passwd:.*winbind' /etc/nsswitch.conf || sed -i -E '/^(passwd|group):/ s/$/ winbind/' /etc/nsswitch.conf
systemctl enable --now winbind smbd >/dev/null 2>&1
for i in $(seq 40); do getent passwd 'HARBOR\alice' >/dev/null 2>&1 && break; sleep 3; done
