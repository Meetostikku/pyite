grep -q 'server signing = mandatory' /etc/samba/smb.conf || sed -i '/^\[global\]/a \    server signing = mandatory' /etc/samba/smb.conf
systemctl restart smbd
