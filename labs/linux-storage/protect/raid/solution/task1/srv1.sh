export MDADM_NO_UDEV=1 DM_DISABLE_UDEV=1
mdadm --detail /dev/md/office >/dev/null 2>&1 || mdadm --create /dev/md/office --run --level=1 --raid-devices=2 /dev/sdb /dev/sdc </dev/null
mdadm --wait /dev/md/office </dev/null || true
