export MDADM_NO_UDEV=1 DM_DISABLE_UDEV=1
cryptsetup isLuks /dev/sde || printf '%s\n' 'Copper-Kettle-1987' | cryptsetup luksFormat --batch-mode --type luks2 --pbkdf-memory 65536 /dev/sde
