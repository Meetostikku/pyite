sed -i "/^UUID=$(blkid -s UUID -o value /dev/sdb2) /s/ sw  0 0/ sw,pri=10  0 0/" /etc/fstab
swapoff /dev/sdb2
swapon -a
