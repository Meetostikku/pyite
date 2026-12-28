dd if=/dev/zero of=/srv/data/swapfile bs=1M count=128 status=none
chmod 600 /srv/data/swapfile
mkswap /srv/data/swapfile
echo "/srv/data/swapfile  none  swap  sw,pri=5  0 0" >> /etc/fstab
swapon -a
