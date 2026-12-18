# srv1: the office server, with three new, empty 1 GiB disks for LVM: /dev/sdb, /dev/sdc and /dev/sdd. Each is
# an image file attached as a loop device (pyite-disks, in the image); the VM's own disks are taken out of this
# container's /dev. device-mapper names are the VM's, shared by every lab, so this lab's volume group has a name
# no other lab uses: vgoffice.
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
pyite-disks attach sdb 1G
pyite-disks attach sdc 1G
pyite-disks attach sdd 1G
pyite-disks lock
systemctl start pyite-disks
true
