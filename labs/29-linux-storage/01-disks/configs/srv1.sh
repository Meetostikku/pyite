# srv1: the office server, with two new, empty disks. Each disk is an image file attached as a loop device
# (pyite-disks, in the image): /dev/sdb is 2 GiB and /dev/sdc 1 GiB. pyite-disks lock takes the VM's own disks
# out of this container's /dev, so nothing here can reach them, and pyite-disks.service makes the partition
# nodes (/dev/sdb1 ...) that udev makes on a real server.
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
pyite-disks attach sdb 2G
pyite-disks attach sdc 1G
pyite-disks lock
systemctl start pyite-disks
mkdir -p /srv
true
