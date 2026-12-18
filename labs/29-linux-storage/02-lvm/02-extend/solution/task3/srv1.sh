lvcreate -n logs -L 1.5G vgoffice
mkfs.xfs -q -L logs /dev/vgoffice/logs
mkdir -p /srv/logs
echo "/dev/vgoffice/logs  /srv/logs  xfs  defaults  0 2" >> /etc/fstab
mount -a
