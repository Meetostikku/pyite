cat > /usr/local/bin/backup-age <<'SCRIPT'
#!/bin/bash
# backup-age: print the date in each backup's name and how many days old it is.
# usage: backup-age [FILE...]   (no FILE: every *.tar.gz in /srv/backup)
set -euo pipefail

today=$(date +%s)                 # now, in seconds since 1970-01-01 UTC

if [[ $# -gt 0 ]]; then
  files=("$@")
else
  shopt -s nullglob
  files=(/srv/backup/*.tar.gz)
  shopt -u nullglob
fi
if [[ ${#files[@]} -eq 0 ]]; then echo "no backups"; exit 1; fi

for path in "${files[@]}"; do
  name=${path##*/}       # strip the folder: office-2026-12-14.tar.gz
  date=${name#*-}        # strip up to the first -: 2026-12-14.tar.gz
  date=${date%%[. ]*}    # strip from the first dot or space: 2026-12-14
  days=$(( (today - $(date -d "$date" +%s)) / 86400 ))
  echo "$name: $date, $days days old"
done
if [[ $# -eq 0 ]]; then echo "${#files[@]} backups, newest: ${files[-1]##*/}"; fi
SCRIPT
chmod 755 /usr/local/bin/backup-age
