grep -q '^/srv/nfs/projects ' /etc/exports || echo '/srv/nfs/projects  192.168.29.0/24(rw,sync,no_subtree_check)' >> /etc/exports   # once
exportfs -ra
systemctl enable --now nfs-server
