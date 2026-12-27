cat > /usr/local/bin/srvcheck <<'SCRIPT'
#!/bin/bash
# srvcheck: check the newest backup and the space on /, and log the result to the journal.
# usage: srvcheck [-q] [-d DIR] [-a DAYS]
set -euo pipefail

dir=/srv/backup   # where the backups are
max_age=2         # days before the newest backup counts as too old
max_used=90       # per cent of / in use before it counts as a problem
quiet=no

usage() {
  echo "usage: srvcheck [-q] [-d DIR] [-a DAYS]" >&2
  exit 2
}

# report PRIORITY MESSAGE: send MESSAGE to the journal, and to the terminal unless -q
report() {
  logger -t srvcheck -p "user.$1" -- "$2"
  if [[ $quiet = no ]]; then echo "$2"; fi
}

while getopts qd:a: opt; do
  case $opt in
    q) quiet=yes ;;
    d) dir=$OPTARG ;;
    a) max_age=$OPTARG ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
if [[ $# -gt 0 ]]; then usage; fi

problems=0

shopt -s nullglob
backups=("$dir"/*.tar.gz)
shopt -u nullglob
if [[ ${#backups[@]} -eq 0 ]]; then
  report warning "no backups in $dir"
  problems=$((problems + 1))
else
  newest=${backups[-1]}
  age=$(( ($(date +%s) - $(stat -c %Y "$newest")) / 86400 ))
  if [[ ! -s $newest ]]; then
    report warning "newest backup ${newest##*/} is empty"
    problems=$((problems + 1))
  elif [[ $age -gt $max_age ]]; then
    report warning "newest backup ${newest##*/} is $age days old"
    problems=$((problems + 1))
  else
    report info "backup ok: ${newest##*/}, $age days old"
  fi
fi

used=$(df --output=pcent / | tail -n 1 | tr -dc '0-9')
if [[ $used -gt $max_used ]]; then
  report warning "disk / is $used% full"
  problems=$((problems + 1))
else
  report info "disk ok: / is $used% full"
fi

if [[ $problems -gt 0 ]]; then
  report err "$problems problem(s) found"
  exit 1
fi
report info "all checks passed"
SCRIPT
chmod 755 /usr/local/bin/srvcheck
