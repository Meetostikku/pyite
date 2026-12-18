cat > /usr/local/bin/log-summary <<'SCRIPT'
#!/bin/bash
# log-summary: count the failed logins per user in an authentication log.
# usage: log-summary [LOG]   (default /var/log/office/auth.log)
set -euo pipefail

log=${1:-/var/log/office/auth.log}
declare -A failed=()   # user -> number of failed logins
order=()               # each user once, in the order they first failed
total=0

while read -r line; do
  [[ $line == *" login failed "* ]] || continue
  user=${line##*user=}   # everything after the last user=
  user=${user%% *}       # up to the first space
  if [[ -z ${failed[$user]:-} ]]; then order+=("$user"); fi
  failed[$user]=$(( ${failed[$user]:-0} + 1 ))
  total=$((total + 1))
done < "$log"

for user in "${order[@]}"; do
  echo "$user ${failed[$user]}"
done
echo "total $total"
SCRIPT
chmod 755 /usr/local/bin/log-summary
