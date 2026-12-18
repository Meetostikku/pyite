# srv1: the office server, with two disks (image files on loop devices, pyite-disks; the VM's own disks are taken out
# of this container's /dev). /dev/sdb holds /srv/data (sdb1), /srv/spool (sdb2, made with few inodes) and an old
# file system that was never checked after a crash (sdb3, not mounted). /dev/sdc holds /srv/logs (XFS) and is read
# all day by the backup job.
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
# fill PATH: refuse unless PATH is on one of this lab's disks, never on the container's overlay root (the VM's disk, #862)
fill_ok() { [ "$(findmnt -n -o FSTYPE -T "$1")" != overlay ] || { echo "pyite-init: $1 is not on a lab disk" >&2; exit 1; }; }
pyite-disks attach sdb 1G; pyite-disks attach sdc 512M
pyite-disks lock; systemctl start pyite-disks
# sgdisk without -q: measured, sgdisk -q exits 0 and writes no table
sgdisk -n1:0:+400M -c1:data -n2:0:+128M -c2:spool -n3:0:+128M -c3:old /dev/sdb >/dev/null; sgdisk -n1:0:0 -c1:logs /dev/sdc >/dev/null
pyite-disks sync
mkfs.ext4 -q -L data /dev/sdb1; mkfs.ext4 -q -L spool -N 2048 /dev/sdb2; mkfs.ext4 -q -L old /dev/sdb3; mkfs.xfs -q -L logs /dev/sdc1
mkdir -p /srv/data /srv/spool /srv/logs /srv/old
cat >> /etc/fstab <<'X'
LABEL=data   /srv/data   ext4  defaults  0 2
LABEL=spool  /srv/spool  ext4  defaults  0 2
LABEL=logs   /srv/logs   xfs   defaults  0 2
X
mount -a
# every fill below writes into these mounts: stop here if one is missing, so nothing lands on the container's root
for m in /srv/data /srv/spool /srv/logs; do mountpoint -q $m || { echo "pyite-init: $m is not mounted" >&2; exit 1; }; fill_ok $m; done
# /srv/data: the shop's files, and an application cache nobody cleans
mkdir -p /srv/data/shop/orders /srv/data/app/cache/2025 /srv/data/app/cache/2026 /srv/data/backups
for m in 01 02 03 04 05 06 07 08 09 10 11 12; do fallocate -l 22M /srv/data/app/cache/2025/blob-$m.bin; done
fallocate -l 18M /srv/data/app/cache/2026/blob-01.bin; fallocate -l 30M /srv/data/backups/shop-db.dump
for i in $(seq 1 200); do printf 'order %s\n' "$i" > /srv/data/shop/orders/order-$i.txt; done
# /srv/spool: one small file per web session; expired ones were never removed
mkdir -p /srv/spool/sessions/active /srv/spool/sessions/expired
for i in $(seq 1 40); do printf 'session %s\n' "$i" > /srv/spool/sessions/active/s$i; done
i=0; while [ $i -lt 4096 ] && printf 'old session\n' > /srv/spool/sessions/expired/e$i 2>/dev/null; do i=$((i + 1)); done   # until the inodes run out (2048)
# /dev/sdb3: an old file system with files on it; one inode is wiped, as a crash can leave it
mount /dev/sdb3 /srv/old || exit 1; fill_ok /srv/old; mkdir -p /srv/old/letters; for n in a b c d; do printf 'letter %s\n' $n > /srv/old/letters/$n.txt; done; umount /srv/old
debugfs -w -R "clri /letters/b.txt" /dev/sdb3 >/dev/null 2>&1
# /srv/logs and the backup job that reads /dev/sdc
for d in 1 2 3; do fallocate -l 60M /srv/logs/web-$d.log; done
cat > /usr/local/bin/backup-read <<'X'
#!/bin/bash
# backup-read: reads the logs disk over and over, as a backup job does, slowly enough to leave the server usable
while :; do dd if=/dev/sdc of=/dev/null bs=1M count=8 iflag=direct status=none; sleep 0.5; done
X
chmod 755 /usr/local/bin/backup-read
printf '[Unit]\nDescription=Backup of the logs disk\n\n[Service]\nExecStart=/usr/local/bin/backup-read\nNice=10\n' > /etc/systemd/system/backup.service
systemctl daemon-reload; systemctl start backup
mkdir -p /root/answers
true
