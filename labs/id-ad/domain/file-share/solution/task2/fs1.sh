mkdir -p /srv/projects
[ -e /srv/projects/plan.txt ] || echo "Harbor office project plan" > /srv/projects/plan.txt
chgrp -R 'HARBOR\staff' /srv/projects; chmod 2770 /srv/projects; chmod 0660 /srv/projects/plan.txt
grep -q '^\[projects\]' /etc/samba/smb.conf || cat >> /etc/samba/smb.conf <<'CONF'

[projects]
    path = /srv/projects
    valid users = @HARBOR\staff
    read only = no
CONF
systemctl restart smbd
