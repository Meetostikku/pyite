# nas1: the office file server. Each share is its own file system, as each would be its own disk or volume. They are
# tmpfs, the container's own memory: the container's root is an overlay file system, which the kernel's NFS server
# refuses to export (measured), so /srv/nfs is a tmpfs too and is the NFS version 4 root (fsid=0 in /etc/exports).
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
ip addr add 192.168.29.10/24 dev eth1; ip link set eth1 up
groupadd -g 2000 projects
useradd -m -u 1001 -s /bin/bash -G projects alice; useradd -m -u 1002 -s /bin/bash -G projects bob
useradd -m -u 1003 -s /bin/bash carol
mkdir -p /srv/nfs && mount -t tmpfs -o size=16m,mode=755 nfsroot /srv/nfs
mkdir -p /srv/nfs/projects /srv/nfs/archive /srv/nfs/home
mount -t tmpfs -o size=128m,mode=2775,gid=2000 projects /srv/nfs/projects
mount -t tmpfs -o size=64m,mode=755 archive /srv/nfs/archive
mount -t tmpfs -o size=128m,mode=755 home /srv/nfs/home
printf 'Office plan 2026\n' > /srv/nfs/projects/plan.txt; chown alice:projects /srv/nfs/projects/plan.txt; chmod 664 /srv/nfs/projects/plan.txt
for y in 2023 2024 2025; do printf 'Annual report %s\n' $y > /srv/nfs/archive/report-$y.txt; done
for u in alice bob; do mkdir /srv/nfs/home/$u; cp /etc/skel/.[bp]* /srv/nfs/home/$u/; printf 'notes of %s\n' $u > /srv/nfs/home/$u/notes.txt; chown -R $u:$u /srv/nfs/home/$u; chmod 700 /srv/nfs/home/$u; done
cat > /etc/exports <<'X'
# /etc/exports: what nas1 shares, with whom and how (exports(5)). Apply changes with: exportfs -ra
# The NFS version 4 root: version 4 clients name shares relative to it, as nas1:/projects
/srv/nfs        192.168.29.0/24(ro,fsid=0,no_subtree_check)
X
true
