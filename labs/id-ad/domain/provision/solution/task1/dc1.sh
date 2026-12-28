if [ ! -e /var/lib/samba/private/sam.ldb ]; then
  rm -f /etc/samba/smb.conf
  samba-tool domain provision --realm=AD.HARBOR.TEST --domain=HARBOR --server-role=dc --dns-backend=SAMBA_INTERNAL \
    --use-rfc2307 --host-ip=10.40.0.11 --adminpass='Harbor-Admin-2026' \
    --option='interfaces = lo eth1' --option='bind interfaces only = yes' >/dev/null
fi
cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
systemctl unmask samba-ad-dc >/dev/null 2>&1
systemctl enable --now samba-ad-dc >/dev/null 2>&1
for i in $(seq 90); do (echo > /dev/tcp/10.40.0.11/389) 2>/dev/null && samba-tool domain info 10.40.0.11 >/dev/null 2>&1 && break; sleep 2; done
