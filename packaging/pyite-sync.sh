#!/usr/bin/env bash
# Put a release's files (an unpacked release tarball, or Homebrew's copy) into a PYITE folder, keeping the
# learner's own work. Used by `pyite up`, `pyite update` and get-pyite.sh; not for a git checkout (use git pull).
#   pyite-sync.sh SRC DEST      SRC: the new release's tree; DEST: the PYITE folder (made if missing)
# DEST/.pyite-files lists each file the last sync wrote, with its sha256. A file changed since then (a course
# lab edited in the builder, say) is copied to DEST/.run/update-backup/<old version>/ before the new one is
# written; a file the new release dropped is removed (or, if changed, moved there). Never touched: .run/
# (progress, lab state, downloaded videos), reviews/, and packs/ but its README.
# PYITE_SYNC_DRY=1: print what would change and change nothing.
set -euo pipefail
SRC="$(cd "${1:?usage: pyite-sync.sh SRC DEST}" && pwd)"; DEST="${2:?usage: pyite-sync.sh SRC DEST}"
[[ -f "$SRC/VERSION" && -f "$SRC/vm/up.sh" ]] || { echo "$SRC is not a PYITE release (no VERSION or vm/up.sh)"; exit 2; }
if [[ -e "$DEST/.git" ]]; then echo "$DEST is a git checkout: update it with git pull, not this."; exit 2; fi
mkdir -p "$DEST"; DEST="$(cd "$DEST" && pwd)"
if command -v sha256sum >/dev/null; then SUM=(sha256sum); else SUM=(shasum -a 256); fi
DRY="${PYITE_SYNC_DRY:-}"
MAN="$DEST/.pyite-files"
OLD_VER="$(cat "$DEST/VERSION" 2>/dev/null || echo unknown)"; NEW_VER="$(cat "$SRC/VERSION")"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
keep='^(\.run/|reviews/|packs/|\.pyite-files$)'
# "<sha256>  <path>" lines, sorted by path; a file the learner keeps is never listed
hashes() { (cd "$1" && { find . -type f | sed 's#^\./##' | LC_ALL=C sort | { grep -Ev "$keep" || true; } | tr '\n' '\0' \
            | xargs -0 "${SUM[@]}" 2>/dev/null || true; } | { grep -v '  -$' || true; }); }
hashes "$SRC" > "$tmp/src"
[[ -f "$SRC/packs/README.md" ]] && (cd "$SRC" && "${SUM[@]}" packs/README.md) >> "$tmp/src"
touch "$tmp/old"; [[ -f "$MAN" ]] && cp "$MAN" "$tmp/old"
# the DEST copies of every path the old manifest or the new release names
awk '{print substr($0, 67)}' "$tmp/src" "$tmp/old" | LC_ALL=C sort -u > "$tmp/paths"
(cd "$DEST" && while IFS= read -r p; do [[ -f "$p" ]] && printf '%s\0' "$p"; done < "$tmp/paths" \
   | xargs -0 "${SUM[@]}" 2>/dev/null || true) | { grep -v '  -$' || true; } > "$tmp/dest"
# actions: copy <p> (new or unchanged by the learner), save <p> (changed by the learner: back up, then copy),
# drop <p> (gone from the release, unchanged), move <p> (gone, changed: back up, then remove)
awk -v OLDF="$tmp/old" -v DESTF="$tmp/dest" '
  BEGIN { while ((getline l < OLDF) > 0) old[substr(l, 67)] = substr(l, 1, 64)
          while ((getline l < DESTF) > 0) cur[substr(l, 67)] = substr(l, 1, 64) }
  { p = substr($0, 67); h = substr($0, 1, 64); src[p] = 1
    if (!(p in cur)) print "copy " p
    else if (cur[p] == h) next
    else if ((p in old) && old[p] == cur[p]) print "copy " p
    else print "save " p }
  END { for (p in old) if (!(p in src) && (p in cur)) print (cur[p] == old[p] ? "drop " : "move ") p }
' "$tmp/src" | LC_ALL=C sort -k2 > "$tmp/actions"
n() { grep -c "^$1 " "$tmp/actions" || true; }
copies=$(n copy); saves=$(n save); drops=$(n drop); moves=$(n move)
backup="$DEST/.run/update-backup/$OLD_VER"
if [[ -n "$DRY" ]]; then
  echo "PYITE $OLD_VER -> $NEW_VER in $DEST: $copies files to write, $saves changed by you (backed up first),"
  echo "  $drops to remove, $moves removed but changed by you (backed up)."
  grep -E '^(save|move) ' "$tmp/actions" | sed 's/^/  /' || true
  exit 0
fi
{ grep -E '^(save|move) ' "$tmp/actions" || true; } | cut -c6- | while IFS= read -r p; do
  mkdir -p "$backup/$(dirname "$p")"; cp -p "$DEST/$p" "$backup/$p"
done
{ grep -E '^(drop|move) ' "$tmp/actions" || true; } | cut -c6- | while IFS= read -r p; do rm -f "$DEST/$p"; done
{ grep -E '^(copy|save) ' "$tmp/actions" || true; } | cut -c6- > "$tmp/write"
[[ -s "$tmp/write" ]] && (cd "$SRC" && tar -cf - -T "$tmp/write") | (cd "$DEST" && tar -xpf -)
cp "$tmp/src" "$MAN"
echo "PYITE $NEW_VER is in $DEST ($copies files written, $((drops + moves)) removed)."
if (( saves + moves )); then
  echo "  Files you had changed ($((saves + moves))) were backed up first, to $backup"
fi
