if grep -q '^[[:space:]]*dns forwarder' /etc/samba/smb.conf; then
  sed -i 's/^\([[:space:]]*dns forwarder[[:space:]]*=\).*/\1 10.40.0.2/' /etc/samba/smb.conf
else
  sed -i '/^\[global\]/a \	dns forwarder = 10.40.0.2' /etc/samba/smb.conf
fi
systemctl restart samba-ad-dc
for i in $(seq 90); do (echo > /dev/tcp/10.40.0.11/389) 2>/dev/null && samba-tool domain info 10.40.0.11 >/dev/null 2>&1 && host -W 2 www.harbor.test 10.40.0.11 >/dev/null 2>&1 && break; sleep 2; done
