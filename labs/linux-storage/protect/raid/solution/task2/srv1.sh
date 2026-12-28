export MDADM_NO_UDEV=1 DM_DISABLE_UDEV=1
[ "$(blkid -o value -s TYPE /dev/md/office)" = ext4 ] || mkfs.ext4 -q -L office /dev/md/office
mkdir -p /srv/office
mountpoint -q /srv/office || mount /dev/md/office /srv/office
[ -s /srv/office/ledger.txt ] || seq -f "invoice %06g paid" 1 50000 > /srv/office/ledger.txt
sha256sum /srv/office/ledger.txt > /root/ledger.sha256
