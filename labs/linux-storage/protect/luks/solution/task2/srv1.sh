export MDADM_NO_UDEV=1 DM_DISABLE_UDEV=1
if ! cryptsetup status officesafe >/dev/null 2>&1; then
  printf '%s\n' 'Copper-Kettle-1987' | cryptsetup open --type luks2 /dev/sde officesafe ||
    cryptsetup open --type luks2 --key-file /root/officesafe.key /dev/sde officesafe </dev/null
fi
[ "$(blkid -o value -s TYPE /dev/mapper/officesafe)" = ext4 ] || mkfs.ext4 -q -L vault /dev/mapper/officesafe
mkdir -p /srv/vault
mountpoint -q /srv/vault || mount /dev/mapper/officesafe /srv/vault
[ -s /srv/vault/payroll.txt ] || printf 'payroll December: Alice 4100, Ben 3900\n' > /srv/vault/payroll.txt
sync
