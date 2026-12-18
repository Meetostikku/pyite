grep -q '^/srv/nfs/home ' /etc/exports || echo '/srv/nfs/home      192.168.29.0/24(rw,sync,no_subtree_check)' >> /etc/exports   # once
exportfs -ra
