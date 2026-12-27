[ -e /root/restore-test/private/sam.ldb ] ||
  samba-tool domain backup restore --backup-file="$(ls -t /root/backups/samba-backup-*.tar.bz2 | head -1)" \
    --newservername=DC3 --targetdir=/root/restore-test
