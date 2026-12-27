if [ ! -e /var/lib/samba/private/sam.ldb ]; then
  rm -f /etc/samba/smb.conf
  samba-tool domain join ad.harbor.test DC -U administrator --password='Harbor-Admin-2026' --dns-backend=SAMBA_INTERNAL \
    --option='interfaces = lo eth1' --option='bind interfaces only = yes' --option='idmap_ldb:use rfc2307 = yes' >/dev/null 2>&1
fi
cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
systemctl unmask samba-ad-dc >/dev/null 2>&1
systemctl enable --now samba-ad-dc >/dev/null 2>&1
for i in $(seq 60); do samba-tool drs showrepl --summary 2>/dev/null | grep -q "ALL GOOD" && break; sleep 3; done
