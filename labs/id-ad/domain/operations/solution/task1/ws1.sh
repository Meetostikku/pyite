mkdir -p /root/backups
ls /root/backups/samba-backup-*.tar.bz2 >/dev/null 2>&1 ||
  samba-tool domain backup online --server=dc1.ad.harbor.test --targetdir=/root/backups -U administrator%Harbor-Admin-2026
