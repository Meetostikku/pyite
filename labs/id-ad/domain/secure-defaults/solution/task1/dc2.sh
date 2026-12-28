grep -q 'kdc supported enctypes' /etc/samba/smb.conf || sed -i '/^\[global\]/a \	kdc supported enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96\n\tkdc default domain supported enctypes = aes256-cts-hmac-sha1-96 aes128-cts-hmac-sha1-96' /etc/samba/smb.conf
systemctl restart samba-ad-dc
for i in $(seq 60); do samba-tool domain info 10.40.0.12 >/dev/null 2>&1 && break; sleep 2; done
