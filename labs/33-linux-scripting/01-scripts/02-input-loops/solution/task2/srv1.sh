cat > /usr/local/bin/backup-check <<'SCRIPT'
#!/bin/bash
# backup-check: say whether backup files look usable.
# usage: backup-check [-v] FILE...
verbose=no
while getopts v opt; do
  case $opt in
    v) verbose=yes ;;
    *) echo "usage: backup-check [-v] FILE..." >&2; exit 2 ;;
  esac
done
shift $((OPTIND - 1))
[[ $# -gt 0 ]] || { echo "usage: backup-check [-v] FILE..." >&2; exit 2; }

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
