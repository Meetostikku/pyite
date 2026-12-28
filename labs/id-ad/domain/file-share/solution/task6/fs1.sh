if ! grep -q 'idmap config HARBOR : backend = ad' /etc/samba/smb.conf; then
  sed -i 's/^\([[:space:]]*idmap config HARBOR : backend =\) rid$/\1 ad\n    idmap config HARBOR : schema_mode = rfc2307/' /etc/samba/smb.conf
fi
net cache flush >/dev/null 2>&1
systemctl restart winbind
for i in $(seq 40); do [ "$(getent passwd 'HARBOR\alice' | cut -d: -f3)" = 10101 ] && break; sleep 3; done
# the folder's group number came from the rid back end: give it to staff's new number
chgrp -R 'HARBOR\staff' /srv/projects
systemctl restart smbd
