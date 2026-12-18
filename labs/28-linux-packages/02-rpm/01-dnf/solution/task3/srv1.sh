id=$(dnf history list | awk -F'|' '/install acme-report/ {gsub(/ /, "", $1); print $1; exit}')
dnf -y history undo "$id"
