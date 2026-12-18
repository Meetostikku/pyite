mkdir -p /srv/data/www /var/www
echo "/srv/data/www  /var/www  none  bind  0 0" >> /etc/fstab
mount /var/www
