mkdir -p /srv/web
echo "/dev/vgoffice/web  /srv/web  ext4  defaults  0 2" >> /etc/fstab
mount -a
