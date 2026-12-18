mkdir -p /srv/data
mountpoint -q /srv/data || mount /dev/sdb1 /srv/data
