cat > /usr/local/bin/rotate-uploads <<'SCRIPT'
#!/bin/bash
# rotate-uploads: move scans older than 30 days from SRC (default /srv/uploads) to DEST (default /srv/archive)
set -euo pipefail
src=${1:-/srv/uploads}
dest=${2:-/srv/archive}
mkdir -p "$dest"
find "$src" -name '*.pdf' -mtime +30 -print0 | while IFS= read -r -d '' f; do
  mv -- "$f" "$dest/"
  echo "moved $f"
done
SCRIPT
chmod 755 /usr/local/bin/rotate-uploads
