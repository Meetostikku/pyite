# Ticket 2: names travel from find to mv whole, with no word splitting or globbing on the way.
cat > /usr/local/bin/archive-old <<'EOT'
#!/bin/bash
# archive-old [SRC] [DEST]: moves files older than 30 days from SRC (/srv/reports/old) into DEST (/srv/archive).
src=${1:-/srv/reports/old}
dest=${2:-/srv/archive}
find "$src" -type f -mtime +30 -print0 | while IFS= read -r -d '' f; do
  mv -- "$f" "$dest"/
  echo "archived: $(basename "$f")"
done
EOT
