export MDADM_NO_UDEV=1 DM_DISABLE_UDEV=1
conf=/etc/mdadm/mdadm.conf
grep -q '^DEVICE /dev/sd\[b-e\]$' $conf || echo 'DEVICE /dev/sd[b-e]' >> $conf
grep -q '^ARRAY /dev/md/office ' $conf || mdadm --detail --brief /dev/md/office >> $conf
mountpoint -q /srv/office && umount /srv/office
mdadm --stop /dev/md/office
mdadm --assemble --scan
mount /dev/md/office /srv/office
