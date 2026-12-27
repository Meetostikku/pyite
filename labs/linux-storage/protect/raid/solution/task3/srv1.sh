export MDADM_NO_UDEV=1 DM_DISABLE_UDEV=1
if mdadm --detail /dev/md/office | grep -Eq 'active sync +/dev/sdc$'; then
  mdadm /dev/md/office --fail /dev/sdc
fi
if mdadm --detail /dev/md/office | grep -Eq 'faulty +/dev/sdc$'; then
  mdadm /dev/md/office --remove /dev/sdc
fi
