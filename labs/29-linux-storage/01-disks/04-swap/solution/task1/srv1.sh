mkswap -L swap /dev/sdb2
echo "UUID=$(blkid -s UUID -o value /dev/sdb2)  none  swap  sw  0 0" >> /etc/fstab
swapon -a
