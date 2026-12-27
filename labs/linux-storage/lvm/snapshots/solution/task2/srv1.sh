echo "Opening hours: closed" > /srv/web/index.html
mkdir -p /srv/websnap
mount -o ro /dev/vgoffice/websnap /srv/websnap
