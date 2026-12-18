mkdir -p /srv/archive
echo "LABEL=archive  /srv/archive  ext4  ro,nosuid,nodev,noexec  0 2" >> /etc/fstab
mount /srv/archive
