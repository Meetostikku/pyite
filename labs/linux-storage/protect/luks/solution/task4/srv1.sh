export MDADM_NO_UDEV=1 DM_DISABLE_UDEV=1
[ -s /root/sde-luks-header.img ] || cryptsetup luksHeaderBackup /dev/sde --header-backup-file /root/sde-luks-header.img </dev/null
chmod 600 /root/sde-luks-header.img
mountpoint -q /srv/vault && umount /srv/vault
cryptsetup status officesafe >/dev/null 2>&1 && cryptsetup close officesafe
cryptsetup open --type luks2 --key-file /root/officesafe.key /dev/sde officesafe </dev/null
mount /dev/mapper/officesafe /srv/vault
