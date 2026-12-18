umount /srv/websnap /srv/web
lvconvert --merge vgoffice/websnap
mount /srv/web
