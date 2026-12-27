cat > /usr/local/bin/backup-check <<'SCRIPT'
#!/bin/bash
# backup-check: say whether backup files look usable.
# usage: backup-check [-v] [-d DIR] [-o REPORT] [FILE...]   (no FILE: every backup in DIR)
set -euo pipefail

verbose=no
dir=/srv/backup
report=

usage() {
  echo "usage: backup-check [-v] [-d DIR] [-o REPORT] [FILE...]" >&2
  exit 2
}

# check_one FILE: print one line about FILE; return 0 if it looks usable, 1 if not
check_one() {
  local f=$1
  if [[ $verbose = yes ]]; then echo "checking $f"; fi
  case $f in
    *.tar.gz | *.tgz | *.tar.zst) ;;
    *) echo "NOT A BACKUP $f"; return 1 ;;
  esac
  if [[ ! -e $f ]]; then
    echo "MISSING $f"; return 1
  elif [[ ! -s $f ]]; then
    echo "EMPTY $f"; return 1
  fi
  echo "OK $f"
}

while getopts vd:o: opt; do
  case $opt in
    v) verbose=yes ;;
    d) dir=$OPTARG ;;
    o) report=$OPTARG ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))

if [[ $# -eq 0 ]]; then
  shopt -s nullglob
  set -- "$dir"/*.tar.gz "$dir"/*.tgz "$dir"/*.tar.zst
  shopt -u nullglob
  if [[ $# -eq 0 ]]; then echo "NO BACKUPS in $dir"; exit 1; fi
fi

tmp=$(mktemp /tmp/backup-check.XXXXXX)
trap 'rm -f "$tmp"' EXIT

checked=0
problems=0
for f in "$@"; do
  checked=$((checked + 1))
  check_one "$f" >> "$tmp" || problems=$((problems + 1))
done
echo "checked $checked, problems $problems" >> "$tmp"

cat "$tmp"
if [[ -n $report ]]; then mv "$tmp" "$report"; fi
if [[ $problems -gt 0 ]]; then exit 1; fi
SCRIPT
chmod 755 /usr/local/bin/backup-check
