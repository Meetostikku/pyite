# srv1: the office server, with four new, empty 1 GiB disks: /dev/sdb, /dev/sdc, /dev/sdd and /dev/sde. Each is
# an image file attached as a loop device (pyite-disks, in the image); the VM's own disks are taken out of this
# container's /dev. md arrays and device-mapper devices belong to the VM's kernel, which every lab shares:
# - the RAID array is named office (/dev/md/office) and mdadm gives it the highest md number free in the kernel
#   (md127 when no other lab has an array), so two labs never ask for the same md number;
# - the LUKS device is opened as officesafe, a device-mapper name no other lab uses (as vgoffice in storage-lvm).
# systemd-udevd runs in the container, but the container's /dev is no devtmpfs, so udev can make links and never the
# device nodes (/dev/md127, /dev/dm-0) that mdadm and cryptsetup wait for. root's shells set MDADM_NO_UDEV (mdadm(8))
# and DM_DISABLE_UDEV (lvm(8); libdevmapper, which cryptsetup uses) so the tools make their own nodes, as LVM does here
# by lvm.conf. The solutions set them too.
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
pyite-disks attach sdb 1G
pyite-disks attach sdc 1G
pyite-disks attach sdd 1G
pyite-disks attach sde 1G
pyite-disks lock
systemctl start pyite-disks
grep -q MDADM_NO_UDEV /root/.bashrc || echo 'export MDADM_NO_UDEV=1 DM_DISABLE_UDEV=1   # mdadm and cryptsetup make their own device nodes (lab)' >> /root/.bashrc
true
