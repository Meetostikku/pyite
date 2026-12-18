mkdir -p /srv/logs
echo "UUID=$(blkid -s UUID -o value /dev/sdb1)  /srv/data  ext4  defaults  0 2" >> /etc/fstab
echo "UUID=$(blkid -s UUID -o value /dev/sdb3)  /srv/logs  xfs   defaults  0 2" >> /etc/fstab
umount /srv/data
mount -a
