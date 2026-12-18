echo "Opening hours: 9 to 5" > /srv/web/index.html
lvcreate -s -n websnap -L 200M vgoffice/web
