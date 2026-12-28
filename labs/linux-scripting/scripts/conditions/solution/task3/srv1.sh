cat > /usr/local/bin/backup-check <<'SCRIPT'
#!/bin/bash
# backup-check: say whether one backup file looks usable.
f=$1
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
