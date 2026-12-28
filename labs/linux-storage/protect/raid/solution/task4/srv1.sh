export MDADM_NO_UDEV=1 DM_DISABLE_UDEV=1
mdadm --detail /dev/md/office | grep -Eq '/dev/sdd$' || mdadm /dev/md/office --add /dev/sdd
mdadm --wait /dev/md/office </dev/null || true
if ! mdadm --detail /dev/md/office | grep -Eq '/dev/sdc$'; then
  mdadm --zero-superblock /dev/sdc
  mdadm /dev/md/office --add /dev/sdc
fi
