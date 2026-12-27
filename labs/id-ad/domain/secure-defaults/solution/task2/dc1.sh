grep -q 'ntlm auth = disabled' /etc/samba/smb.conf || sed -i '/^\[global\]/a \	ntlm auth = disabled' /etc/samba/smb.conf
systemctl restart samba-ad-dc
for i in $(seq 60); do samba-tool domain info 10.40.0.11 >/dev/null 2>&1 && break; sleep 2; done
