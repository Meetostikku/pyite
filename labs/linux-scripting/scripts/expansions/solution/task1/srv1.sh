cat > /usr/local/bin/backup-age <<'SCRIPT'
#!/bin/bash
# backup-age: print the date in each backup's name.
# usage: backup-age FILE...
set -euo pipefail

for path in "$@"; do
  name=${path##*/}       # strip the folder: office-2026-12-14.tar.gz
  date=${name#*-}        # strip up to the first -: 2026-12-14.tar.gz
  date=${date%%[. ]*}    # strip from the first dot or space: 2026-12-14
  echo "$name: $date"
done
SCRIPT
chmod 755 /usr/local/bin/backup-age
