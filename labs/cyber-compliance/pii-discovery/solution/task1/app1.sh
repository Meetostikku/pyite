# Task 1: search every file under /srv and /var/log/shop, archives included, for four kinds of personal data,
# keep card-number candidates only if they pass the Luhn check, and write one line per file that has any.
mkdir -p /root/evidence
inv=/root/evidence/pii-inventory.txt
: > "$inv"
scan() {   # $1 = the name to record; the content arrives on stdin
  tmp=$(mktemp); cat > "$tmp"; types=""
  grep -qE '\b[0-9]{3}-[0-9]{2}-[0-9]{4}\b' "$tmp" && types="$types,ssn"
  grep -oE '\b[0-9]{13,19}\b' "$tmp" | luhn | grep -q . && types="$types,pan"
  grep -qE '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}' "$tmp" && types="$types,email"
  grep -qE '\(?[0-9]{3}\)? ?[0-9]{3}-[0-9]{4}\b' "$tmp" && types="$types,phone"
  [ -n "$types" ] && echo "$1 ${types#,}" >> "$inv"
  rm -f "$tmp"
}
find /srv /var/log/shop -type f | sort | while read -r f; do
  case "$f" in
    *.tar.gz|*.tgz) tar -xzOf "$f" | scan "$f" ;;
    *) scan "$f" < "$f" ;;
  esac
done
cat "$inv"
