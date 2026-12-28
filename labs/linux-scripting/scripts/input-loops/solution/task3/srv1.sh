cat > /usr/local/bin/backup-check <<'SCRIPT'
#!/bin/bash
# backup-check: say whether backup files look usable.
# usage: backup-check [-v] [-d DIR] [FILE...]   (no FILE: every backup in DIR)
verbose=no
dir=/srv/backup
while getopts vd: opt; do
  case $opt in
    v) verbose=yes ;;
    d) dir=$OPTARG ;;
    *) echo "usage: backup-check [-v] [-d DIR] [FILE...]" >&2; exit 2 ;;
  esac
done
shift $((OPTIND - 1))

if [[ $# -eq 0 ]]; then
  shopt -s nullglob
  set -- "$dir"/*.tar.gz "$dir"/*.tgz "$dir"/*.tar.zst
  shopt -u nullglob
  [[ $# -gt 0 ]] || { echo "NO BACKUPS in $dir"; exit 1; }
fi

status=0
for f in "$@"; do
  [[ $verbose = yes ]] && echo "checking $f"
  case $f in
    *.tar.gz | *.tgz | *.tar.zst) ;;
    *) echo "NOT A BACKUP $f"; status=1; continue ;;
  esac
  if [[ ! -e $f ]]; then
    echo "MISSING $f"; status=1
  elif [[ ! -s $f ]]; then
    echo "EMPTY $f"; status=1
  else
    echo "OK $f"
  fi
done
exit $status
SCRIPT
chmod 755 /usr/local/bin/backup-check
