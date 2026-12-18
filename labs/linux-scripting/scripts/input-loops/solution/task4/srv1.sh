cat > /usr/local/bin/user-report <<'SCRIPT'
#!/bin/bash
# user-report: list the accounts people log in with (UID 1000 and up, not nologin), and count them.
# usage: user-report [-f FILE]   (default /etc/passwd)
file=/etc/passwd
while getopts f: opt; do
  case $opt in
    f) file=$OPTARG ;;
    *) echo "usage: user-report [-f FILE]" >&2; exit 2 ;;
  esac
done

count=0
while IFS=: read -r name _ uid _ _ home shell; do
  [[ $uid -ge 1000 && $shell != */nologin ]] || continue
  echo "$name $home $shell"
  count=$((count + 1))
done < "$file"
echo "$count login accounts"
SCRIPT
chmod 755 /usr/local/bin/user-report
