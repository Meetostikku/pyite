cat > /usr/local/bin/backup-check <<'SCRIPT'
#!/bin/bash
# backup-check: say whether one backup file looks usable.
f=$1
[[ -n $f ]] || { echo "usage: backup-check FILE" >&2; exit 2; }

case $f in
  *.tar.gz | *.tgz | *.tar.zst) ;;          # a backup's name: go on
  *) echo "NOT A BACKUP $f"; exit 1 ;;
esac

if [[ ! -e $f ]]; then
  echo "MISSING $f"
  exit 1
elif [[ ! -s $f ]]; then
  echo "EMPTY $f"
  exit 1
else
  echo "OK $f"
fi
SCRIPT
chmod 755 /usr/local/bin/backup-check
