mkdir -p /mnt/projects
mountpoint -q /mnt/projects || mount -t nfs nas1:/projects /mnt/projects
