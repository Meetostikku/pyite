# srv1: the office server, with three disks (image files on loop devices, pyite-disks): /dev/sdb 256 MiB holds
# /srv/data, /dev/sdc and /dev/sdd 512 MiB each make the volume group vgarch for /srv/archive. The VM's own disks are
# taken out of this container's /dev.
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
# fill PATH: refuse unless PATH is on one of this lab's disks, never on the container's overlay root (the VM's disk, #862)
fill_ok() { [ "$(findmnt -n -o FSTYPE -T "$1")" != overlay ] || { echo "pyite-init: $1 is not on a lab disk" >&2; exit 1; }; }
ip route del default dev eth0 2>/dev/null || true
ip addr add 192.168.29.21/24 dev eth1; ip link set eth1 up
pyite-disks attach sdb 256M; pyite-disks attach sdc 512M; pyite-disks attach sdd 512M
pyite-disks lock; systemctl start pyite-disks
# /srv/data and the report service that writes to it
sgdisk -n1:0:0 -t1:8300 -c1:data /dev/sdb >/dev/null; pyite-disks sync   # not sgdisk -q: it writes no table
mkfs.ext4 -q -L data /dev/sdb1; mkdir -p /srv/data; mount /dev/sdb1 /srv/data || exit 1; fill_ok /srv/data; mkdir -p /srv/data/reports
cat > /usr/local/bin/reportd <<'X'
#!/bin/bash
# reportd: writes a line to its log every minute. It opens the log once, at start, as many daemons do.
exec 3>>/srv/data/reports/report.log
while :; do echo "$(date -Is) report done" >&3; sleep 60; done
X
chmod 755 /usr/local/bin/reportd
printf '[Unit]\nDescription=Nightly report writer\n\n[Service]\nExecStart=/usr/local/bin/reportd\n\n[Install]\nWantedBy=multi-user.target\n' > /etc/systemd/system/reportd.service
systemctl daemon-reload; systemctl enable --now reportd >/dev/null 2>&1; sleep 1
dd if=/dev/zero bs=1M count=210 status=none >> /srv/data/reports/report.log   # a debug log that ran all night
rm /srv/data/reports/report.log
# /srv/archive on vgarch: full, then extended yesterday without its file system
pvcreate -q /dev/sdc; vgcreate -q vgarch /dev/sdc; lvcreate -q -y -n archive -l 100%FREE vgarch
mkfs.ext4 -q -L archive /dev/vgarch/archive; mkdir -p /srv/archive; mount /dev/vgarch/archive /srv/archive || exit 1; fill_ok /srv/archive
for y in 2019 2020 2021 2022 2023 2024 2025; do fallocate -l 64M /srv/archive/scans-$y.tar; done
fallocate -l 4M /srv/archive/scans-2026.tar   # this year's so far; with it, df shows the archive 100% used (the rest is root's reserve)
pvcreate -q /dev/sdd; vgextend -q vgarch /dev/sdd; lvextend -q -l +100%FREE vgarch/archive
# the projects share from nas1, mounted as at boot
mkdir -p /mnt/projects
printf 'nas1:/projects  /mnt/projects  nfs  vers=4.2  0 0\n' >> /etc/fstab
systemctl daemon-reload
for i in $(seq 60); do timeout 1 bash -c '</dev/tcp/nas1/2049' 2>/dev/null && break; sleep 1; done   # nas1's NFS server is up
systemctl start --no-block remote-fs.target >/dev/null 2>&1
true
