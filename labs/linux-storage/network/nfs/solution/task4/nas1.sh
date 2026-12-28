grep -q '^/srv/nfs/archive ' /etc/exports || echo '/srv/nfs/archive   192.168.29.21(ro,no_subtree_check)' >> /etc/exports   # once
exportfs -ra
