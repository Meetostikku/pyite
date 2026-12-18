# nas1: the office file server. /srv/nfs is the NFS version 4 root and projects a share on its own tmpfs, as in
# series storage-network (the container's overlay root can't be exported).
timeout 60 systemctl is-system-running --wait >/dev/null 2>&1
ip addr add 192.168.29.10/24 dev eth1; ip link set eth1 up
groupadd -g 2000 projects; useradd -m -u 1001 -s /bin/bash -G projects alice
mkdir -p /srv/nfs && mount -t tmpfs -o size=16m,mode=755 nfsroot /srv/nfs
mkdir -p /srv/nfs/projects && mount -t tmpfs -o size=64m,mode=2775,gid=2000 projects /srv/nfs/projects
printf 'Office plan 2026\n' > /srv/nfs/projects/plan.txt; chown alice:projects /srv/nfs/projects/plan.txt
cat > /etc/exports <<'X'
# /etc/exports: what nas1 shares, with whom and how (exports(5)). Apply changes with: exportfs -ra
/srv/nfs           192.168.29.0/24(ro,fsid=0,no_subtree_check)
/srv/nfs/projects  192.168.29.0/24(rw,no_subtree_check)
X
true
