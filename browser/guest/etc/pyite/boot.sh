#!/bin/busybox sh
# First thing init runs in the browser VM: mounts, modules, then tells the page (serial 0) that boot is done.
/bin/busybox --install -s 2>/dev/null
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
mount -t proc proc /proc 2>/dev/null
mount -t sysfs sys /sys
mount -t tmpfs nodes /var/lib/pyite/nodes
cp -a /run /var/lib/pyite/nodes/.run   # the image's own /run (daemons' home dirs): lib.sh node() copies it per node
mount -t tmpfs run /run
mount -t tmpfs tmp /tmp
mkdir -p /run/netns /var/run/frr /dev/pts && chown frr:frr /var/run/frr
mount -t devpts devpts /dev/pts 2>/dev/null
mount --make-rshared /
hostname -F /etc/hostname
ip link set lo up
for m in af_packet veth bridge 8021q; do modprobe $m || echo "modprobe $m failed"; done
echo "PYITE_BOOT_DONE $(cut -d' ' -f1 /proc/uptime)" > /dev/ttyS0
