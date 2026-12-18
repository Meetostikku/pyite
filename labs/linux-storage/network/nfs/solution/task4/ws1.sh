mkdir -p /mnt/archive
cat > /etc/systemd/system/mnt-archive.mount <<'U'
[Unit]
Description=Annual reports from nas1, read-only

[Mount]
What=nas1:/archive
Where=/mnt/archive
Type=nfs
Options=ro

[Install]
WantedBy=remote-fs.target
U
systemctl daemon-reload
systemctl enable --now mnt-archive.mount
