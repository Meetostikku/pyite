umount /mnt/projects 2>/dev/null
echo 'nas1:/projects  /mnt/projects  nfs  defaults  0 0' >> /etc/fstab
systemctl daemon-reload
systemctl start mnt-projects.mount
