export MDADM_NO_UDEV=1 DM_DISABLE_UDEV=1
if [ ! -s /root/officesafe.key ]; then
  dd if=/dev/urandom of=/root/officesafe.key bs=64 count=1 status=none
  chmod 600 /root/officesafe.key
fi
cryptsetup open --test-passphrase --key-file /root/officesafe.key /dev/sde </dev/null 2>/dev/null ||
  printf '%s\n' 'Copper-Kettle-1987' | cryptsetup luksAddKey --pbkdf-memory 65536 /dev/sde /root/officesafe.key
printf '%s\n' 'Seven-Quiet-Ferns-31' | cryptsetup open --test-passphrase /dev/sde 2>/dev/null ||
  printf '%s\n' 'Seven-Quiet-Ferns-31' | cryptsetup luksAddKey --pbkdf-memory 65536 --key-file /root/officesafe.key /dev/sde
if printf '%s\n' 'Copper-Kettle-1987' | cryptsetup open --test-passphrase /dev/sde 2>/dev/null; then
  printf '%s\n' 'Copper-Kettle-1987' | cryptsetup luksRemoveKey /dev/sde
fi
